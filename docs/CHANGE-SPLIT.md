# Splitting a change into "proven safe" and "needs review"

Status: proposal. Nothing described here is built yet.

## The idea

A developer finishes some work. The working tree holds many kinds of edit at once: formatting, comments, renames,
new tests, and real changes in behaviour. Today all of it goes into one pull request and gets the same review.

The proposal is to split that change before it is pushed:

1. The part that **provably cannot change behaviour** goes first, with a light review.
2. The **tests-only** part goes second.
3. Everything else, the part that changes what the software does, goes in its own commit and gets the full review.

Reviewers then spend their time on a smaller change that contains only behaviour, and the mechanical part does not
wait behind it.

![One change, split by proof](diagrams/change-split.svg)

## How "safe" is decided

By proof, never by opinion. The model does not decide what is safe.

A script compiles the code twice: once from the base branch, once with the candidate changes added. It then compares
the compiled class files byte for byte. If the bytes are the same, the program is the same, so the change cannot have
altered behaviour. Formatting, comments, Javadoc, import order and local renames all pass this test.

Two more kinds of change are accepted as safe:

- **Documentation only.** Markdown and diagrams do not run.
- **Recipe changes that can be reproduced.** Running the same OpenRewrite recipe on the base branch gives the same diff, so the origin of the change is known.

The script does not need to recognise business code. Anything it cannot prove safe is treated as needing review.

## The three groups

| Group | What is in it | How it is pushed |
|---|---|---|
| 1. Proven safe | identical compiled output, documentation only, reproducible recipe changes | first, light review, proof line attached |
| 2. Tests only | new or changed test code; cannot change production code, must pass | second |
| 3. Needs review | logic, configuration, SQL, dependency versions, public interfaces, log messages, annotations | own commit and pull request, full review |

A file that mixes both kinds of change is split by hunk when the proof still holds for the safe hunks. Otherwise the
whole file goes into group 3.

## What the developer does in IntelliJ

One-time setting: Settings, Version Control, Git, tick **Enable staging area**. The Commit window then has two
sections, Staged and Unstaged, and only the staged part is committed.

1. Run the split script. It prints the three groups, writes one patch per group, and prints one staging command for group 1.
2. Run that command in the terminal. The agent never stages, commits or pushes.
3. Look at the Commit window. Staged now holds exactly the proven-safe changes. Unstaged holds everything else.
4. Run the verify step. It compares what is staged with group 1 and prints PASS or FAIL.
5. Commit and push from the Commit window.
6. Repeat for group 2. Leave group 3 for its own commit and pull request.

The split is valid for the working tree as it was when the script ran. After further edits, run it again; the verify
step catches the case where that was forgotten.

## Why it is worth doing

- **No tokens.** It is two compiles of the touched modules and a file comparison. The model is optional, only to describe each group in words.
- **Smaller reviews.** The reviewer reads only behaviour changes, which is where review time is short.
- **Evidence.** The proof line states why a change had a light review, which is what an auditor asks.
- **No hiding.** Logic cannot be slipped into a "formatting" change, because the compiled bytes would differ.
- **Works for everyone.** It applies to changes made by hand as well as to changes made by an agent.

## Limits

- "Cannot break" is true only for group 1. Tests-only and everything else are lower risk, not zero risk.
- Branch rules may still require an approval for the safe push. The proof makes that approval quick; it does not remove it.
- Configuration files, SQL and other resources change behaviour without changing class files, so they always go to group 3.
- The touched modules must compile on the developer's machine, on the base branch and with the change.
- Changelists in IntelliJ are not supported for mixed files; the staging area is the supported way.
