//! The trust-critical half of `upgrade`: download a release binary, check it
//! against a signed checksums.txt, and swap it into place.

const std = @import("std");
const builtin = @import("builtin");
const zcli = @import("zcli");
const minisign = @import("minisign.zig");

/// All network traffic goes through zcli's safe-defaults HTTP client, which
/// enforces TLS, bounded (decompressed) bodies, bounded redirects with
/// credential stripping, and a per-request timeout.
const http = zcli.http;

// Security limits for HTTP responses
const MAX_BINARY_SIZE = 100 * 1024 * 1024; // 100MB for binary downloads
const MAX_CHECKSUMS_SIZE = 1024 * 1024; // 1MB for checksums file
const MAX_SIGNATURE_SIZE = 4 * 1024; // 4KB — a minisign signature is ~300 bytes

// Per-request deadlines. std.http.Client has no timeout of its own — an
// unreachable or stalled peer would otherwise hang forever.
/// Interactive API calls made by the upgrade command itself.
const api_timeout: std.Io.Duration = .fromSeconds(30);
/// The binary download — generous (binaries can be ~100MB on slow
/// connections), but still bounded so a dead peer cannot hang the command.
const download_timeout: std.Io.Duration = .fromSeconds(15 * 60);

/// Build a release-asset download URL. Releases are tagged `{cli_name}-v{version}`.
fn buildDownloadUrl(allocator: std.mem.Allocator, base: []const u8, repo: []const u8, cli_name: []const u8, version: []const u8, asset_name: []const u8) ![]u8 {
    return std.fmt.allocPrint(allocator, "{s}/{s}/releases/download/{s}-v{s}/{s}", .{ base, repo, cli_name, version, asset_name });
}

/// Fetch and integrity-check the release asset into `dir` (the private scratch
/// directory), leaving a verified `binary_name` behind on success. This is the
/// security-load-bearing pipeline: download the asset, then `verifyChecksum`
/// (which — when `public_key` is set — first authenticates checksums.txt under
/// the pinned minisign key, fail closed). Every failure aborts before the file
/// is trusted; the caller's atomic swap runs only if this returns cleanly.
///
/// `download_base` is the release-download host (`https://github.com` in
/// production; a loopback base in tests). Factored out of `executeUpgrade` so
/// the whole fetch→download→verify path can be driven against a fake GitHub in
/// an integration test without a live command context.
pub fn downloadAndVerify(
    allocator: std.mem.Allocator,
    io: std.Io,
    err_out: *std.Io.Writer,
    download_base: []const u8,
    dir: std.Io.Dir,
    repo: []const u8,
    cli_name: []const u8,
    version: []const u8,
    binary_name: []const u8,
    public_key: ?[]const u8,
) !void {
    try downloadBinary(allocator, io, err_out, download_base, dir, repo, cli_name, version, binary_name);
    try verifyChecksum(allocator, io, err_out, download_base, dir, repo, cli_name, version, binary_name, public_key);
}

/// Download the release binary into `dir` (the private scratch directory) as a
/// file named `binary_name`. `download_base` is the release-download host
/// (`https://github.com` in production; a loopback base in tests).
fn downloadBinary(allocator: std.mem.Allocator, io: std.Io, err_out: *std.Io.Writer, download_base: []const u8, dir: std.Io.Dir, repo: []const u8, cli_name: []const u8, version: []const u8, binary_name: []const u8) !void {
    const url = try buildDownloadUrl(allocator, download_base, repo, cli_name, version, binary_name);
    defer allocator.free(url);

    var client = http.Client.init(allocator, io, .{
        .max_response_bytes = MAX_BINARY_SIZE,
        .timeout = download_timeout,
    });
    defer client.deinit();

    var response = try client.get(url);
    defer response.deinit();

    // Check for rate limiting
    if (response.status == .too_many_requests) {
        err_out.print("GitHub API rate limit exceeded while downloading binary.\n", .{}) catch {};
        return error.RateLimitExceeded;
    }

    if (response.status != .ok) {
        switch (response.status) {
            .not_found => {
                err_out.print("Error: Binary not found at URL: {s}\n", .{url}) catch {};
                err_out.print("Expected binary name: {s}\n", .{binary_name}) catch {};
                err_out.print("Verify that the release contains binaries for your platform.\n", .{}) catch {};
            },
            else => err_out.print("Failed to download binary from {s}, status: {}\n", .{ url, response.status }) catch {},
        }
        return error.FailedToDownloadBinary;
    }

    // Write to file. Exclusive: the scratch dir was freshly created and is
    // private, so anything already sitting at this name is an attack or a bug.
    var temp_file = try dir.createFile(io, binary_name, .{ .exclusive = true });
    defer temp_file.close(io);
    try temp_file.writeStreamingAll(io, response.body);
}

/// Verify the integrity of the downloaded binary at `binary_name` within `dir`.
///
/// When `public_key` is non-null, `checksums.txt` is first authenticated against
/// its `checksums.txt.minisig` signature under the pinned key — fail closed —
/// so the digest we compare the binary against is one we've cryptographically
/// trusted, not merely one that happened to ship in the same release.
fn verifyChecksum(allocator: std.mem.Allocator, io: std.Io, err_out: *std.Io.Writer, download_base: []const u8, dir: std.Io.Dir, repo: []const u8, cli_name: []const u8, version: []const u8, binary_name: []const u8, public_key: ?[]const u8) !void {
    // Download checksums.txt (published as a release asset alongside the binaries)
    const checksums_url = try buildDownloadUrl(allocator, download_base, repo, cli_name, version, "checksums.txt");
    defer allocator.free(checksums_url);

    var client = http.Client.init(allocator, io, .{
        .max_response_bytes = MAX_CHECKSUMS_SIZE,
        .timeout = api_timeout,
    });
    defer client.deinit();

    var response = try client.get(checksums_url);
    defer response.deinit();

    // Check for rate limiting
    if (response.status == .too_many_requests) {
        err_out.print("GitHub API rate limit exceeded while downloading checksums.\n", .{}) catch {};
        return error.RateLimitExceeded;
    }

    if (response.status != .ok) {
        switch (response.status) {
            .not_found => {
                err_out.print("Error: Checksums file not found at URL: {s}\n", .{checksums_url}) catch {};
                err_out.print("Refusing to install an unverifiable binary.\n", .{}) catch {};
            },
            else => err_out.print("Failed to download checksums from {s}, status: {}\n", .{ checksums_url, response.status }) catch {},
        }
        return error.FailedToDownloadChecksums;
    }

    // Authenticate checksums.txt under the pinned signing key before trusting a
    // single byte of it. This is the check that a compromised publisher — who
    // can rewrite checksums.txt to match a swapped binary — cannot defeat.
    if (public_key) |pinned_key| {
        try verifyChecksumsSignature(allocator, io, err_out, download_base, repo, cli_name, version, response.body, pinned_key);
    }

    // Find the checksum for our binary
    const expected_checksum = parseExpectedChecksum(response.body, binary_name) orelse {
        err_out.print("Error: Checksum not found for binary: {s}\n", .{binary_name}) catch {};
        err_out.print("The checksums.txt file may be incomplete or corrupted.\n", .{}) catch {};
        return error.ChecksumNotFound;
    };

    // Calculate actual checksum of the downloaded binary
    const actual_checksum = try sha256FileHex(io, dir, binary_name);

    // Compare checksums
    if (!std.mem.eql(u8, expected_checksum, &actual_checksum)) {
        err_out.print("Error: Checksum mismatch for binary: {s}\n", .{binary_name}) catch {};
        err_out.print("Expected: {s}\n", .{expected_checksum}) catch {};
        err_out.print("Actual:   {s}\n", .{&actual_checksum}) catch {};
        err_out.print("The downloaded binary may be corrupted or tampered with.\n", .{}) catch {};
        return error.ChecksumMismatch;
    }
}

/// Download `checksums.txt.minisig` and verify it against `checksums_body` under
/// the pinned minisign `public_key_b64`. Fails closed on every unhappy path — a
/// missing signature asset, a malformed pinned key, or an invalid signature all
/// abort the upgrade rather than fall back to unverified checksums.
fn verifyChecksumsSignature(
    allocator: std.mem.Allocator,
    io: std.Io,
    err_out: *std.Io.Writer,
    download_base: []const u8,
    repo: []const u8,
    cli_name: []const u8,
    version: []const u8,
    checksums_body: []const u8,
    public_key_b64: []const u8,
) !void {
    // A malformed pinned key is a build-time misconfiguration of the consuming
    // app, not an attack — but it must still fail closed, never silently skip.
    const pinned = minisign.PublicKey.parse(public_key_b64) catch {
        err_out.print("Error: the pinned minisign public key is malformed.\n", .{}) catch {};
        err_out.print("This is a configuration error in the application's build.\n", .{}) catch {};
        return error.InvalidPinnedPublicKey;
    };

    const sig_url = try buildDownloadUrl(allocator, download_base, repo, cli_name, version, "checksums.txt.minisig");
    defer allocator.free(sig_url);

    var client = http.Client.init(allocator, io, .{
        .max_response_bytes = MAX_SIGNATURE_SIZE,
        .timeout = api_timeout,
    });
    defer client.deinit();

    var response = try client.get(sig_url);
    defer response.deinit();

    if (response.status == .too_many_requests) {
        err_out.print("GitHub API rate limit exceeded while downloading signature.\n", .{}) catch {};
        return error.RateLimitExceeded;
    }

    if (response.status != .ok) {
        switch (response.status) {
            .not_found => {
                err_out.print("Error: Signature file not found at URL: {s}\n", .{sig_url}) catch {};
                err_out.print("This release is unsigned; refusing to install an unverifiable binary.\n", .{}) catch {};
            },
            else => err_out.print("Failed to download signature from {s}, status: {}\n", .{ sig_url, response.status }) catch {},
        }
        return error.FailedToDownloadSignature;
    }

    minisign.verify(pinned, response.body, checksums_body) catch |err| {
        err_out.print("Error: signature verification failed for checksums.txt ({s}).\n", .{@errorName(err)}) catch {};
        err_out.print("The release may have been tampered with. Refusing to install.\n", .{}) catch {};
        return error.SignatureVerificationFailed;
    };

    // Bind the signature to THIS release. The primary signature above only
    // authenticates checksums.txt, which names artifacts but carries no version
    // — so a compromised publisher could drop an older release's binary,
    // checksums.txt, and its genuine .minisig into the latest tag and pass every
    // check above, silently rolling the user back to a previously-signed
    // (possibly vulnerable) build (CWE-294 downgrade). minisign's global
    // signature covers the trusted comment, into which the signing ceremony
    // embeds the release tag; verifying that comment binds the artifact to the
    // exact tag we are installing and defeats the replay.
    const expected_tag = try std.fmt.allocPrint(allocator, "{s}-v{s}", .{ cli_name, version });
    defer allocator.free(expected_tag);
    minisign.verifyTrustedComment(pinned, response.body, expected_tag) catch |err| {
        err_out.print("Error: release version verification failed for {s} ({s}).\n", .{ expected_tag, @errorName(err) }) catch {};
        err_out.print("The signed release does not match the version being installed — refusing a possible downgrade/replay.\n", .{}) catch {};
        return error.VersionVerificationFailed;
    };
}

/// Find the expected checksum for `binary_name` in a `checksums.txt` body.
/// Each line is formatted `<sha256-hex>  <filename>`; the first line whose
/// filename contains `binary_name` wins. Returns the hex digest borrowed from
/// `content`, or null if no matching entry exists.
/// Find the digest for exactly `binary_name` in a checksums.txt. Lines are
/// `<hex digest>  <filename>` (shasum/sha256sum format; the filename may carry
/// a leading `*` binary-mode marker). The filename column is compared exactly
/// — the previous whole-line substring match could pick the line for
/// `myapp-x86_64-linux-debug` when looking for `myapp-x86_64-linux` and fail
/// the upgrade with a bogus checksum mismatch.
fn parseExpectedChecksum(content: []const u8, binary_name: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        var parts = std.mem.tokenizeAny(u8, line, " \t");
        const digest = parts.next() orelse continue;
        var name = parts.next() orelse continue;
        if (std.mem.startsWith(u8, name, "*")) name = name[1..];
        if (std.mem.eql(u8, name, binary_name)) return digest;
    }
    return null;
}

/// Compute the lowercase hex SHA-256 digest of `sub_path` within `dir`.
fn sha256FileHex(io: std.Io, dir: std.Io.Dir, sub_path: []const u8) ![64]u8 {
    const file = try dir.openFile(io, sub_path, .{});
    defer file.close(io);

    var read_buf: [8192]u8 = undefined;
    var file_reader = file.reader(io, &read_buf);
    return sha256ReaderHex(&file_reader.interface);
}

/// Compute the lowercase hex SHA-256 digest of everything `reader` yields.
/// A mid-stream read error is propagated to the caller rather than treated
/// as EOF - hashing only the bytes read so far would produce a truncated
/// digest that a genuine local I/O failure (e.g. a flaky disk) would then
/// misreport as a checksum mismatch/tamper event.
fn sha256ReaderHex(reader: *std.Io.Reader) ![64]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var buffer: [8192]u8 = undefined;
    while (true) {
        const n = reader.readSliceShort(&buffer) catch |e| return e;
        if (n == 0) break;
        hasher.update(buffer[0..n]);
    }

    var hash_bytes: [32]u8 = undefined;
    hasher.final(&hash_bytes);
    return std.fmt.bytesToHex(&hash_bytes, .lower);
}

/// Replace `target_path` (an absolute path, or a path within `dir`) with the
/// binary at `new_binary_path` (within `dir`), keeping the old binary safe at
/// every step. The strategy differs by platform because Windows will not let
/// you overwrite the image of a *running* executable — only rename it aside:
///
/// Common prologue: copy the new binary to `{target}.new` and (on Unix) mark it
/// executable, so a failure before the swap never touches the live binary.
///
/// Unix: a single atomic rename of `{target}.new` over the target does the swap.
/// rename() is atomic on the same filesystem, so at every instant the target is
/// either the whole old binary or the whole new one — a crash mid-swap leaves
/// the original intact. That property already IS the crash-recovery guarantee,
/// so no separate `{target}.backup` copy is made: it only doubled disk usage
/// and was the weakest link (a best-effort copy that could silently fail).
///
/// Windows: the running .exe can't be overwritten or deleted, but it CAN be
/// renamed. So rename the target to `{target}.backup` (moving the live image
/// out of the way), then rename `{target}.new` into its place. The backup is
/// the still-mapped old image — the OS won't let us delete it until this
/// process exits, so cleanup is best-effort and the next upgrade's rename
/// simply replaces it.
///
/// The move-aside of the live image must go through Win32 `MoveFileExW`, NOT
/// std's `dir.rename`: std opens the source with GENERIC_WRITE-class access to
/// perform a FileRenameInformation set, and the OS refuses that on the image
/// file of a running process (`error.FileBusy`). `MoveFileExW` opens the source
/// with DELETE access only, which the OS *does* permit on a running image — the
/// one Win32 detail this function turns on. See `moveFileReplaceWindows`.
///
/// Takes the directory and paths as parameters so the swap can be exercised
/// against temp files instead of the live executable.
pub fn replaceBinaryAt(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, new_binary_path: []const u8, target_path: []const u8) !void {
    const temp_path = try std.fmt.allocPrint(allocator, "{s}.new", .{target_path});
    defer allocator.free(temp_path);

    // Prologue: stage the new binary alongside the target, executable (Unix).
    try dir.copyFile(new_binary_path, dir, temp_path, io, .{});
    errdefer dir.deleteFile(io, temp_path) catch {};
    if (builtin.os.tag != .windows) {
        const temp_file = try dir.openFile(io, temp_path, .{});
        defer temp_file.close(io);
        try temp_file.setPermissions(io, .executable_file);
    }

    if (builtin.os.tag == .windows) {
        const backup_path = try std.fmt.allocPrint(allocator, "{s}.backup", .{target_path});
        defer allocator.free(backup_path);

        // Move the live image aside (DELETE-access rename via MoveFileExW, which
        // is legal on a running image where std's rename is not). REPLACE flag
        // overwrites any unlocked stale backup left by a prior upgrade whose
        // process has since exited.
        try moveFileReplaceWindows(allocator, io, dir, target_path, backup_path);
        errdefer moveFileReplaceWindows(allocator, io, dir, backup_path, target_path) catch {};
        // The new binary is not a running image, so a plain rename into place is
        // fine (and target no longer exists after the move-aside).
        try dir.rename(temp_path, dir, target_path, io);

        // The old image stays mapped until this process exits, so it can't be
        // deleted now — leave it; the next upgrade's move-aside overwrites it.
        dir.deleteFile(io, backup_path) catch {};
    } else {
        // Atomically swap the new binary over the old one. On a crash mid-swap
        // the target is still the untouched original (rename is atomic).
        try dir.rename(temp_path, dir, target_path, io);
    }
}

/// `MoveFileExW` (kernel32). We call it only to rename the image of a *running*
/// process aside — the one operation std's `dir.rename` cannot do, because it
/// opens the source with GENERIC_WRITE-class access, which the OS denies on a
/// running image. `MoveFileExW` opens the source with DELETE access only, which
/// is permitted. `BOOL` return / `callconv(.winapi)` mirror the other win32
/// declarations in this repo (see zcli_secrets/credential_manager_windows.zig).
const MOVEFILE_REPLACE_EXISTING: u32 = 0x1;
extern "kernel32" fn MoveFileExW(
    lpExistingFileName: [*:0]const u16,
    lpNewFileName: ?[*:0]const u16,
    dwFlags: u32,
) callconv(.winapi) std.os.windows.BOOL;

/// Rename `src_sub` → `dst_sub` (both within `dir`) via `MoveFileExW` with
/// REPLACE_EXISTING. `MoveFileExW` takes absolute paths, not dir-relative
/// handles, so we resolve `dir`'s own real path and join each sub-path onto it.
/// Resolving the *directory* (not the files) is deliberate: it avoids opening
/// the running image itself just to canonicalize its path. Used for the
/// live-image move-aside — see `replaceBinaryAt`.
fn moveFileReplaceWindows(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    src_sub: []const u8,
    dst_sub: []const u8,
) !void {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const dir_len = try dir.realPath(io, &buf);
    const dir_abs = buf[0..dir_len];

    // The sub-paths may already be absolute (production passes the exe's full
    // path) or relative (the tests pass a bare name within `dir`). Anchor a
    // relative one to `dir`; use an absolute one as-is (path.join concatenates
    // naively and would double the root of an absolute component).
    const src_abs = try absWithin(allocator, dir_abs, src_sub);
    defer allocator.free(src_abs);
    const dst_abs = try absWithin(allocator, dir_abs, dst_sub);
    defer allocator.free(dst_abs);

    const src_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, src_abs);
    defer allocator.free(src_w);
    const dst_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, dst_abs);
    defer allocator.free(dst_w);

    if (!MoveFileExW(src_w.ptr, dst_w.ptr, MOVEFILE_REPLACE_EXISTING).toBool()) {
        return error.FileBusy;
    }
}

/// Return `sub` as an absolute path: unchanged (duped) if already absolute,
/// otherwise joined onto `dir_abs`. Caller owns the result.
fn absWithin(allocator: std.mem.Allocator, dir_abs: []const u8, sub: []const u8) ![]u8 {
    if (std.fs.path.isAbsolute(sub)) return allocator.dupe(u8, sub);
    return std.fs.path.join(allocator, &.{ dir_abs, sub });
}

test "parseExpectedChecksum - finds matching binary" {
    const content =
        "aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111  myapp-x86_64-linux\n" ++
        "bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222  myapp-aarch64-macos\n";

    const linux = parseExpectedChecksum(content, "myapp-x86_64-linux").?;
    try std.testing.expectEqualStrings("aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111", linux);

    const macos = parseExpectedChecksum(content, "myapp-aarch64-macos").?;
    try std.testing.expectEqualStrings("bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222bbbb2222", macos);
}

test "parseExpectedChecksum - missing binary returns null" {
    const content = "abc123  myapp-x86_64-linux\n";
    try std.testing.expectEqual(@as(?[]const u8, null), parseExpectedChecksum(content, "myapp-windows"));
    try std.testing.expectEqual(@as(?[]const u8, null), parseExpectedChecksum("", "myapp-x86_64-linux"));
}

test "parseExpectedChecksum - tolerates trailing newline and no final newline" {
    const with_nl = "deadbeef  bin\n";
    const without_nl = "deadbeef  bin";
    try std.testing.expectEqualStrings("deadbeef", parseExpectedChecksum(with_nl, "bin").?);
    try std.testing.expectEqualStrings("deadbeef", parseExpectedChecksum(without_nl, "bin").?);
}

test "parseExpectedChecksum - exact filename match, not substring" {
    // The -debug asset's name CONTAINS the wanted name and sorts first; a
    // substring match would return its digest and doom the verify step.
    const content =
        "dddd0000dddd0000dddd0000dddd0000dddd0000dddd0000dddd0000dddd0000  myapp-x86_64-linux-debug\n" ++
        "aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111  myapp-x86_64-linux\n";

    const digest = parseExpectedChecksum(content, "myapp-x86_64-linux").?;
    try std.testing.expectEqualStrings("aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111aaaa1111", digest);

    // And a name that only exists as a substring of another is NOT found.
    try std.testing.expectEqual(@as(?[]const u8, null), parseExpectedChecksum(content, "x86_64-linux"));
}

test "parseExpectedChecksum - tolerates binary-mode marker and CRLF" {
    // `shasum -b` / `sha256sum -b` prefix the filename with `*`; Windows
    // tooling may emit CRLF line endings.
    const content = "cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234 *myapp-x86_64-windows.exe\r\n";
    const digest = parseExpectedChecksum(content, "myapp-x86_64-windows.exe").?;
    try std.testing.expectEqualStrings("cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234cafe1234", digest);
}

test "sha256FileHex - matches known digest" {
    // SHA-256 of the empty input is a well-known constant.
    const empty_digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // Write an empty file and hash it through the real file-reading path.
    {
        const f = try tmp.dir.createFile(std.testing.io, "empty.bin", .{});
        f.close(std.testing.io);
    }

    const digest = try sha256FileHex(std.testing.io, tmp.dir, "empty.bin");
    try std.testing.expectEqualStrings(empty_digest, &digest);
}

test "sha256FileHex - hashes file contents" {
    // SHA-256 of "abc".
    const abc_digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "data.bin", .data = "abc" });

    const digest = try sha256FileHex(std.testing.io, tmp.dir, "data.bin");
    try std.testing.expectEqualStrings(abc_digest, &digest);
}

test "sha256ReaderHex - propagates a mid-stream read error instead of truncating the digest" {
    // A reader that fails on its very first read stands in for a mid-file
    // I/O failure (e.g. a flaky disk while hashing the fresh download).
    // Before this fix, that error was swallowed as an early EOF, silently
    // hashing zero bytes and misreporting the resulting mismatch as a
    // tampered/corrupted binary rather than a local read failure.
    var failing_reader = std.Io.Reader.failing;
    try std.testing.expectError(error.ReadFailed, sha256ReaderHex(&failing_reader));
}

test "checksum verification - end-to-end parse + hash + compare" {
    // Simulate the pure half of verifyChecksum: parse the expected digest from a
    // checksums.txt body, hash the local binary, and confirm they match/mismatch.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "myapp-x86_64-linux", .data = "abc" });

    const abc_digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    const good = try std.fmt.allocPrint(std.testing.allocator, "{s}  myapp-x86_64-linux\n", .{abc_digest});
    defer std.testing.allocator.free(good);

    const expected = parseExpectedChecksum(good, "myapp-x86_64-linux").?;
    const actual = try sha256FileHex(std.testing.io, tmp.dir, "myapp-x86_64-linux");
    try std.testing.expect(std.mem.eql(u8, expected, &actual));

    // A tampered binary must NOT match the recorded checksum.
    const bad = "0000000000000000000000000000000000000000000000000000000000000000  myapp-x86_64-linux\n";
    const bad_expected = parseExpectedChecksum(bad, "myapp-x86_64-linux").?;
    try std.testing.expect(!std.mem.eql(u8, bad_expected, &actual));
}

test "buildDownloadUrl - binary and checksums asset URLs use the {cli}-v{ver} tag" {
    const a = std.testing.allocator;

    const bin = try buildDownloadUrl(a, "https://github.com", "owner/repo", "myapp", "1.2.3", "myapp-x86_64-linux");
    defer a.free(bin);
    try std.testing.expectEqualStrings(
        "https://github.com/owner/repo/releases/download/myapp-v1.2.3/myapp-x86_64-linux",
        bin,
    );

    const sums = try buildDownloadUrl(a, "https://github.com", "owner/repo", "myapp", "1.2.3", "checksums.txt");
    defer a.free(sums);
    try std.testing.expectEqualStrings(
        "https://github.com/owner/repo/releases/download/myapp-v1.2.3/checksums.txt",
        sums,
    );
}

// ----------------------------------------------------------------------------
// Atomic binary replacement
// ----------------------------------------------------------------------------

test "replaceBinaryAt - swaps in the new binary and removes the backup" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(io, .{ .sub_path = "current", .data = "OLD-BINARY" });
    try tmp.dir.writeFile(io, .{ .sub_path = "downloaded", .data = "NEW-BINARY-CONTENT" });

    try replaceBinaryAt(a, io, tmp.dir, "downloaded", "current");

    // The target now holds the new contents.
    const got = try tmp.dir.readFileAlloc(io, "current", a, .limited(1024));
    defer a.free(got);
    try std.testing.expectEqualStrings("NEW-BINARY-CONTENT", got);

    // Backup and temp artifacts are cleaned up on success.
    try std.testing.expectError(error.FileNotFound, tmp.dir.openFile(io, "current.backup", .{}));
    try std.testing.expectError(error.FileNotFound, tmp.dir.openFile(io, "current.new", .{}));

    // The downloaded source file is left intact (the caller owns its cleanup).
    const src = try tmp.dir.readFileAlloc(io, "downloaded", a, .limited(1024));
    defer a.free(src);
    try std.testing.expectEqualStrings("NEW-BINARY-CONTENT", src);
}

test "replaceBinaryAt - a stale backup from a prior upgrade does not block the swap" {
    // A previous upgrade may have left a {target}.backup behind (on Windows the
    // old image can't be deleted while the replaced process is still running).
    // The next upgrade must still succeed: rename() replaces the unlocked stale
    // backup. This exercises the Windows rename-aside branch on the Windows CI
    // runner (test-core) as well as the Unix path elsewhere.
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(io, .{ .sub_path = "current", .data = "OLD-BINARY" });
    try tmp.dir.writeFile(io, .{ .sub_path = "current.backup", .data = "STALE-BACKUP" });
    try tmp.dir.writeFile(io, .{ .sub_path = "downloaded", .data = "NEW-BINARY-CONTENT" });

    try replaceBinaryAt(a, io, tmp.dir, "downloaded", "current");

    const got = try tmp.dir.readFileAlloc(io, "current", a, .limited(1024));
    defer a.free(got);
    try std.testing.expectEqualStrings("NEW-BINARY-CONTENT", got);
}

test "replaceBinaryAt - a missing new binary leaves the target untouched" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(io, .{ .sub_path = "current", .data = "ORIGINAL" });

    // Copying a nonexistent new binary must fail...
    try std.testing.expectError(error.FileNotFound, replaceBinaryAt(a, io, tmp.dir, "does-not-exist", "current"));

    // ...and the original target must survive unharmed (never renamed over).
    const got = try tmp.dir.readFileAlloc(io, "current", a, .limited(1024));
    defer a.free(got);
    try std.testing.expectEqualStrings("ORIGINAL", got);
}
