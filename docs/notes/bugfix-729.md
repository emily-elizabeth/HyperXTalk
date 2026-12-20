# Updated FreeType, Expat and HarfBuzz (security)

The engine's bundled font and XML libraries are brought up to current
releases (issue #729):

- **FreeType 2.14.3** (was 2.10.4). Fixes CVE-2025-27363, an out-of-bounds
  write when parsing certain font subglyphs.
- **Expat 2.10.0** (was 2.6.4), with the 2025 security fixes. Expat is
  built for Android only, where Skia uses it.
- **HarfBuzz 15.2.0** (was 0.9.28, from 2014), used by the web and Android
  engines. `libgraphics/src/harfbuzz-compat.h` and the build settings in
  `libharfbuzz.gyp` keep text shaping and measurement the same as 0.9.28
  gave.

These updates come from OpenXTalk-Beyond, where they were checked against
the earlier versions' output for the repository's fonts and sample XML.

revXML already parses with libxml2's own entity amplification limit
(a factor of 5), so no change was needed there.
