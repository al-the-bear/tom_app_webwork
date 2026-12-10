# Test Ids

The test ids of every Webwork package (`tom_webwork_*`). The workspace rule is `dart/test_tracking.md` § ID Conventions.

## How an id is formed

A test file is named after the todo that added it (`woneprp5_three_way_merge_test.dart`), and its tests take the todo's code in capitals and a number: `WONEPRP5-26: edits to different sections are not a conflict`. A variant of one test takes a letter segment after the number (`WONEPRP5-26-B`); issuekit reads no lower-case letter in an id.

- **Numbers run on across files.** Several files may share a todo's code (`woneprp5_github_storage_test.dart`, `woneprp5_three_way_merge_test.dart`); a new test takes the next number in use under that code in the package (`grep -rhoE "WONEPRP5-[0-9]+" test | sort -t- -k2 -n | tail -1`).
- **A test added by a later todo to an older file** takes the code of its file and the next free number, or the later todo's own code.
- **A group that carries an id** takes `<CODE>-G<n>` (`WONEQRB11-G1: the pluto_grid fork carries only its recorded commits`), never the id of a test inside it.
- **A test with several set-ups** (a live test that is skipped without its environment) is declared once, with `skip:` giving the reason, never as a second test with the same id.

## Unique in the package

Every id is unique in its package: `issuekit :validate` reports a second use as `Duplicate <id>`, and an issue linked to the id would match every test that carries it.
