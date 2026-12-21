# Deciding what is safe to push first

Status: proposal. Nothing described here is built yet.

## The idea

A developer finishes some work. The working tree holds many kinds of edit at once: formatting, renames,
refactorings, new tests, and real changes in business behaviour. Today all of it goes into one pull request and gets
the same review.

The proposal: before pushing, an agent reviews the change and decides which parts are safe to push first because they
do not touch business behaviour. Those go ahead with a light review. The business change follows in its own pull
request and gets a person's full attention.

![The model decides what is safe to push first](diagrams/change-split.svg)

## Who decides what

The model makes the decision. Scripts make sure it cannot be wrong unnoticed.

**Step 1. A script clears the trivial part, at no token cost.** It compiles the code before and after the change and
compares the compiled class files. Where the bytes are identical, the program is identical: formatting, comments,
import order, local renames. These are cleared at once and the model never reads them.

**Step 2. The model reviews every remaining change.** This is the main step. For each change whose compiled output
differs, the model reads it and decides: non-business, such as a refactoring, a reworded log message or a test, or
business, such as a changed rule, condition or calculation. It gives a one-line reason for each decision.

**Step 3. Scripts confirm each non-business decision.** The tests pass, the public interfaces are unchanged, and the
touched lines are covered by tests. If any check fails, the change goes to review, whatever the model said.

## The three groups

| Group | How it got there | What happens |
|---|---|---|
| Proven safe | identical compiled output, or documentation only | push first |
| Judged safe and checked | the model judged it non-business, and the scripts agreed | push first, with the model's reasons attached |
| Business change | the model judged it business, or a check failed, or it is configuration, SQL or a dependency version | own pull request, full review by a person |

The label tells the reviewer which kind of "safe" they are looking at. "Proven" means it cannot change behaviour.
"Judged safe and checked" means low risk, confirmed by tests. Neither replaces the approval the branch rules require;
they make it quick.

## What the developer does in IntelliJ

One-time setting: Settings, Version Control, Git, tick **Enable staging area**. The Commit window then has two
sections, Staged and Unstaged, and only the staged part is committed.

1. Ask the agent to split the change. It runs the three steps and shows the groups with a reason per change.
2. Correct any decision you disagree with. Your word overrides the model's.
3. Run the one staging command it prints. The agent never stages, commits or pushes.
4. Look at the Commit window. Staged holds the two safe groups. Unstaged holds the business change.
5. Run the verify step. It prints PASS or FAIL.
6. Commit and push the staged part. The business change goes in its own commit and pull request afterwards.

## Why the model does not decide alone

A model judges by reading. It is good at recognising a rename and weak at proving the rename has no side effect.
A changed comparison or a line moved inside a transaction can look harmless and is not. If the model's word were the
only gate, one wrong "safe" would push a defect with a light review, and the label would lose its value. So the model
decides, and a failing check always wins.

## What it costs and what it gives

- **Moderate token use.** The model reads only what the byte comparison could not clear, as changed hunks and not whole files.
- **Smaller reviews.** The reviewer reads only the business change, which is where review time is short.
- **Evidence.** Each safe change carries its reason and its check results, which is what an auditor asks for.
- **Works for everyone.** It applies to changes made by hand as well as to changes made by an agent.

## Limits

- A refactoring with no test coverage cannot be judged safe; it goes to review.
- Configuration files, SQL and dependency versions always go to review. They change behaviour without changing logic.
- The touched modules must compile and their tests must run on the developer's machine.
- The split is valid for the working tree as it was when the agent ran. After further edits, run it again.
