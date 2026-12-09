# Fix log

## 2026-12-09 A store request broke on an app ID with quotes or braces

Symptom: SteamStore.assetsURL(appID: #"1}],"x":{"#) gave an input_json the store can't parse, and text in the ID or language could add fields to the request.
Cause: the JSON was written by string interpolation, so the values were pasted in unescaped.
Fix: assetsURL builds a dictionary and writes it with JSONSerialization; a numeric ID is sent as a number, anything else as a string.
Rule: Never build JSON (or any quoted format) by interpolating strings; build the value and let a serializer escape it.

## 2026-12-09 A file of opening braces crashed the parser

Symptom: KeyValues.parse on 100,000 "{" with no keys crashed the app (stack overflow) instead of giving an empty block.
Cause: Parser.block read a block with no key by calling itself one level deeper without checking maxDepth; only keyed blocks were limited.
Fix: past maxDepth, a keyless block is skipped with skipBlock(), as keyed ones already were.
Rule: Every path into a recursive parser checks the depth limit, not just the common one; test each path with input deeper than the limit.
