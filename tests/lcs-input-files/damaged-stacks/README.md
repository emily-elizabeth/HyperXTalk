# Damaged stack files

Input for `tests/lcs/core/files/damaged-stacks.livecodescript`. A mutation
fuzzer (December 2026) changed small stacks of this repository at random,
and each of these crashed OXT-Beyond 0.2.8-dp.4 when it was opened. Each is
its stack with only the change that caused the crash (the fuzzer's other
changes taken out again, one by one, while it still crashed), so that the
test says what each file is. Like the stacks they were made from (of
LiveCode Community's IDE and tools), they are under the GPL
(`../../../LICENSE`). Offsets count from 0.

| File | Made from | The change | What crashed |
| --- | --- | --- | --- |
| `set-index-past-the-end.livecode` | `ide/Toolset/palettes/revrestore.livecode` (5.5 format) | 53 bytes taken out at offset 92, the start of the stack's custom properties | what followed was read as the stack's extended data, whose nested custom property sets said that one of them was set 1,836,077,923 (the bytes `mpSc` of `tempScript`). The engine made an empty set for every set up to that one, until it had no memory left, and went on with the set it could not make (signal 11 with 2 GiB of address space; with no limit, it used memory until it was killed) |
| `effects-on-a-stack.rev` | `lcidlc/test_harness.rev` (5.5 format) | 4 bytes of the stack's script made 0, at offset 468 | that format keeps the script at the start of the extended data, ending with a nul. The script ended at the first of the four, and the rest of it was read as extended data, which said that the stack had bitmap effects and a `layerMode`. Only a control has them; they were written into the stack as if it were one, over its list of substacks, and the stack, refused for the rest of the damage, crashed when it was deleted (signal 11) |
| `set-not-an-array.livecode` | `ide/Toolset/palettes/inspector/editors/com.livecode.pi.array.livecode` (8.0 format) | the type of the custom property set `cREVGeometryCacheIDs`, at offset 401, made 5 (the empty name) from 13 (an array) | the set was copied as if it were an array (signal 11) |
| `named-set-first.rev` | `ide/Toolset/palettes/revprinterchooser.rev` (2.7 format) | 4 bytes taken out of a script at offset 1398 | the rest of the stack was read from the wrong place, and a card had a named custom property set but not the set with no name, which the format always writes first: the loader went on from the set that was not there (signal 11) |
| `card-id-with-the-compact-bit.rev` | `ide/Toolset/palettes/revprinterchooser.rev` (2.7 format) | the card's id, at offset 330, made 2264925162 from 1002: its top bit set | that bit, in a field's text for a card, marks the compact text of old stack files. The text of the field `Command` for the card, which has none, was taken for compact text with no string, and `strtok` went on from the string it had read last, which can be freed, or from none (signal 11, getting its `htmlText`) |
| `unreadable-array-key.livecode` | `ide/Toolset/palettes/inspector/editors/com.livecode.pi.action.livecode` (7.0 format) | 5 bytes put in at offset 111, in the custom property set `cREVGeneral` (the 5 a fuzzed case of another stack had there) | the set's elements were 26,856 (from 1), and the length of the first one's key 2,105,571,188 bytes. With 2 GiB of address space, as the fuzzer gives an engine, no buffer could be made for the key, the element after it was read anyway, and it was stored with no key (signal 11). With more, the buffer was made, 2 GB of zeros, and the read then failed |
| `text-past-its-paragraph.livecode` | `ide/Toolset/palettes/inspector/editors/com.livecode.pi.svgiconfilter.livecode` (8.1 format) | 39 bytes taken out at offset 751, the end of the text style of the field `filterText` and the start of the next control | the style's run was read with a length of 524,294 characters (from what followed), in a paragraph of 6, and the `htmlText` read on past the end of its text (signal 11) |

Since the fixes (`engine/src/objectpropsets.cpp`, `object.cpp`, `mcio.cpp`,
`cdata.cpp` and `paragraf.cpp`), four of them are refused, as a stack the
engine cannot read always was: the custom property set index, the set that
is not an array and the key that cannot be read are errors, the stack's
bitmap effects and `layerMode` are read and left out, and the rest of the
damage stops the load. The stack whose card has the compact bit and the one
whose style runs past its paragraph open, with the text their fields had
before the change (an empty field, and `Search`, the style's run cut at the
end of the text); so does the stack whose card's sets came without the set
with no name, which is now made first, as it is when there is one. A stack
the engine wrote opens as it did, in every format
(`tests/lcs/core/files/stack-formats.livecodescript`).
