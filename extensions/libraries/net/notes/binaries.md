# The files in `code` and `resources`

The hxtNet library binds libcurl directly from LCB; there is no C code of its
own. The engine loads `libcurl` from the folder in `code` for the platform it
runs on.

| File | What it is | Where it comes from |
|---|---|---|
| `code/arm64-mac/libcurl.dylib` | curl 8.23.0 with OpenSSL 3.5.10, libssh2 1.11.1 and nghttp2 1.71.0 linked in; needs only macOS 12 or later | Built from the projects' source releases, each checked against its SHA-256, by a GitHub Actions run of the library's own repository |
| `code/x86_64-win32/libcurl.dll` | curl 8.23.0, the curl project's official Windows build (`curl-8.23.0_11-win64-mingw.zip`, `bin/libcurl-x64.dll`) | https://curl.se/windows/ ; the same workflow compares it, byte for byte, with that download on every run |
| `code/x86_64-linux/libcurl.so`, `code/arm64-linux/libcurl.so` | A stub with no curl in it: an empty shared library that depends on the system's `libcurl.so.4`, so that the name the bindings use is found | Built by the same workflow with gcc; the build gives the same bytes each time |
| `resources/cacert.pem` | Mozilla's list of certificate authorities, used on Windows only, where the libcurl has no list of its own | As packaged by Homebrew (`ca-certificates` 2026-09-25); the same list is published at https://curl.se/docs/caextract.html |

The library's repository is https://github.com/stam66/hxtNet. It holds the
build scripts (`tools/build-mac-libcurl.sh`, `tools/build-linux-stub.sh`),
the workflow (`.github/workflows/build.yml`), the tests, and beside each file
in `third_party` the workflow run that built it and its SHA-256:

    libcurl.dylib          9e7d343b8278961fe7788c12e3033de1c6de8e1067f1c88a4b40b2402ebbb702
    libcurl.so (x86_64)    a07a930689743e08ab69bd5028de85824ceea3b3d70561301f4efdb29ca69392
    libcurl.so (arm64)     0a0e65b2b50b8d95f035b690e0b7b73b4eed16d9ae3cad708adc03fc20f7b571

from https://github.com/stam66/hxtNet/actions/runs/48358829941.

The libcurl for macOS carries one change to curl,
`tools/curl-sectrust-session.patch` in that repository: with keychain trust,
curl 8.23.0 never reuses a TLS 1.2 session, which breaks FTPS with servers
that require the data connection to reuse the control connection's session
(https://github.com/curl/curl/issues/24345). Drop it when a curl release has
a fix.

On Linux the library uses the system's libcurl (package `libcurl4` on Debian
and Ubuntu, `curl` on Arch), so it has whatever protocols that build has.

The licences of curl and of the libraries built into the two libcurl files
are in `licenses`.

To update: take the artifacts of a later workflow run for macOS and Linux,
a newer official build for Windows, and a newer `cacert.pem`; the certificate
list changes a few times a year.
