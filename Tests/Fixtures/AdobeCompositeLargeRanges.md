`AdobeCompositeLargeRanges.bin` is an independent compatibility oracle for
`AdobeCompositeFontTests.swift`, generated with `buildCompositeFontBinary` from
[CompositeFontMaker](https://github.com/swwwitch/illustrator-scripts/blob/master/jsx/fonts/CompositeFontMaker.jsx)
on 2026-11-09, rather than with TypeCase's writer.

Reference source SHA-256: `3db47ace3fed2ea9f33a48d4660188355ef64ac3ba60993724d8d78d321cd7c1`.
The source is MIT licensed; see `THIRD_PARTY_NOTICES.md` for attribution and terms.
The fixture contains only a composite definition, not font outlines.

Parameters match the `large` test case: name `TypeCase-Large`, Japanese
`HiraKakuProN-W3`, Latin `Helvetica`, numbers `Courier`, and a `Many-Ranges`
custom set assigned to `Helvetica` with 201 singleton ranges at U+1000 + 2*i.
Size and horizontal/vertical scales are 100; baseline shifts are zero.

Illustrator's rearranged-font reader needs one range block per font. A former
100-range splitting rule produced a startup hang; the fixture and explicit
range-block assertions prevent reintroducing that format change.
