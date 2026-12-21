# SEditor – test editor for school

Teacher hosts, students join with a code. Students never get autocorrect, spellcheck or grammar help.

## Teacher
    npm install                       # once
    node server.js --teacher "Ms Lee" # also: --min 250  --port 3000  --code ABC123  --block-open

The terminal prints the **join code**, the student URL and a private teacher link.
Dashboard: minimum words (everyone / per student), **Watch everyone** or open a student live, **Allow opening files** switch,
**Questions** editor (see below), your name (written into `.testresults` files).

## Students – three clients, same server
| Client | Where |
|---|---|
| Browser | open the student URL, enter code + name |
| macOS (SwiftUI) | `mac/build/SEditor.app` – rebuild with `mac/build_app.sh` |
| Windows (WPF) | `windows/publish/SEditor.exe` (self-contained) – rebuild with `dotnet publish -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -o publish` |

Native apps ask for **server address** (`192.168.x.x:3000`), join code and name.

## Questions
Teacher ▸ **Questions**: add / reorder / delete, "Save & send". Students see a list, the current question, **Skip for later** (only while
the answer is empty; it is flagged "skipped – come back" and offered again after the open ones) and **Next**. Minimum words counts all answers together.

## The .testresults file
Written automatically next to the other submissions (`submissions/<date>-<code>/<student>.testresults`):

    <0x89 'S' 'E' 'D'>.seditor
    Owner: <teacher> st <student>
    Verify: <SHA1(teacher)> st <SHA1(student)>

    <test results as JSON: per question status, words, answer>

    [end file]

`node testresults.js file.testresults` prints it and checks the Verify line. (SHA-1 of the names detects hand-edited names; it is not a signature.)

## Files
Web & native: TXT, MD, RTF, DOCX, ODT open/save. Autosaved copies (`.html`, `.txt`, `.testresults`) are kept on the teacher's machine.

## Licence, notices, name
SEditor is free software under the **GNU General Public License v3.0 or later** (`LICENSE`). You may use, study, change and share it,
and any version you distribute must stay under the same terms with its source available. Dependencies and their licences
(all GPL-compatible) are listed in `THIRD_PARTY_NOTICES.md`. "SEditor" is a working name: other unrelated projects use similar names, so
check it before publishing builds under it. Not affiliated with Microsoft, Apple or any word-processor vendor.
