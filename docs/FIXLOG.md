# Fix log

## 2026-12-09 The game a folder is in, found in a library Steam doesn't use

Symptom: Steam.app(containing:) named a game for a folder in a backup copy of a library that Steam doesn't list, and gave the same answer whatever Steam(root:mapPath:) the app had set up.
Cause: it was static: it read the manifests of whatever folder sat above "steamapps/common" in the path, never Steam's libraries, so root and mapPath couldn't apply.
Fix: an instance Steam.app(containing:) looks only in libraries() (mapped, connected), comparing path components case-insensitively; the static one stays for any folder and says so.
Rule: A lookup that answers about "Steam's" (or any service's) data goes through the configured instance, never a static shortcut that rebuilds the location from a path.

## 2026-12-09 A fake game on a second drive was missing from the fake Steam

Symptom: SteamFixture.install(appID:name:in: drive) without addLibrary(drive) first wrote the manifest and folder, but libraries() didn't list the drive and games() didn't show the game, with no error.
Cause: install only updated the libraryfolders.vdf entry whose path matched the library; when none matched, the loop ran zero times and nothing said so.
Fix: install adds the library with addLibrary(_:) when libraryfolders.vdf doesn't list it, then lists the app in it.
Rule: An update that finds nothing to update must either create what's missing or fail loudly; never let an empty match be a silent success.

## 2026-12-09 A value with a line break written over two lines

Symptom: KeyValues.formatted wrote "one\r\ntwo" as a raw carriage return and line feed inside the quotes, so the value spread over two lines of the file and a line-based reader saw a broken pair.
Cause: escaped(_:) walked the String by Character; "\r\n" is one Character in Swift, so it matched neither "\n" nor anything else, and a lone "\r" had no case at all.
Fix: escaped(_:) walks unicodeScalars and escapes \r as well as \\, \", \n and \t.
Rule: When escaping text for a file format, switch over Unicode scalars, never Characters: a grapheme cluster such as "\r\n" hides the scalars the format cares about.

## 2026-12-09 Signed out but the app said signed in

Symptom: with a connection_log.txt holding one byte that isn't UTF-8, isSignedIn said true after Steam had ended its session signed out ([U:1:0]), so a game started through Steam never opened.
Cause: the log was read with String(contentsOf:encoding: .utf8), which fails on any bad byte; the nil was read as "didn't sign out". It also loaded the whole log, which grows forever.
Fix: Steam.tail(of:bytes:) reads the last 256 KB and decodes it with String(decoding:as: UTF8.self) before lastSessionSignedOut.
Rule: Read files another program writes with lenient decoding, never a strict one that turns one bad byte into "no file"; for an append-only log read only the end you need.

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
