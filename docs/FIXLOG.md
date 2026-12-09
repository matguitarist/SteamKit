# Fix log

## 2026-12-09 A file of opening braces crashed the parser

Symptom: KeyValues.parse on 100,000 "{" with no keys crashed the app (stack overflow) instead of giving an empty block.
Cause: Parser.block read a block with no key by calling itself one level deeper without checking maxDepth; only keyed blocks were limited.
Fix: past maxDepth, a keyless block is skipped with skipBlock(), as keyed ones already were.
Rule: Every path into a recursive parser checks the depth limit, not just the common one; test each path with input deeper than the limit.
