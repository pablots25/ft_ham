# Releasing FT Ham

How a version goes from a branch to the App Store and a GitHub Release.

## Cadence

- **Patch releases (1.3.x)** every one to two weeks while there are fixes. App Review usually takes one to two days, so a short cycle gets fixes to operators fast.
- **Minor releases (1.x.0)** when features that sat behind a Remote Config flag are ready to turn on.
- A release goes out when the notes are written and the checks below pass, not on a fixed date.

## Branches and tags

The repository uses gitflow:

- `develop` collects finished `feature/*` and `fix/*` branches.
- `hotfix/X.Y.Z` (from `main`) or `release/X.Y.Z` (from `develop`) is where a version is prepared.
- A version is finished when Apple approves its build, not when it goes to review. While it is in review the branch stays open, and a rejection is fixed there with a new build of the same version.
- Once approved, a release branch is merged `--no-ff` into `main` and `develop`. A hotfix branch is merged into `main` and into the open release branch instead of `develop` (the release carries it to `develop`), or into `develop` when no release is open.
- Tags are annotated, have no `v` prefix (`1.3.2`), and sit on the `main` merge commit.
- `ft_ham_premium` gets the same tag on the commit that was built.

## Version files

- `VERSION` (repo root) holds the marketing version. It is the only version the CI can read, because `ft8_ham.xcodeproj` is not in git.
- `scripts/bump_version.sh X.Y.Z BUILD` updates the Xcode project (when present) and `VERSION` together.
- Only Archive reports the bare `X.Y.Z`. Debug builds report `X.Y.Z-debug`, and Release builds made with Run, Test or Profile report `X.Y.Z-dev` (`FTHAM_DEV_SUFFIX_build` in the project, added by `bump_version.sh`). Crashlytics and Analytics events from development builds therefore never mix with a shipped version: filter by the bare version to see real users only. `release.sh` stops if an archive reports anything other than `X.Y.Z`.
- A local project that has not been through `bump_version.sh` since this change gets the suffix with `python3 scripts/set_marketing_version.py ft8_ham.xcodeproj/project.pbxproj X.Y.Z`.
- The release commit is `chore(release): bump version to X.Y.Z (build N)`.

## Release notes

Each release has notes written for operators, not a commit list.

1. Draft them from the commits since the last tag:

   ```bash
   scripts/release_notes.sh 1.3.2
   ```

   This writes `.github/RELEASE_NOTES.md` with the commits grouped as New, Improved and Fixed.

2. Rewrite the draft by hand:
   - Open with a thank you to new supporters and to anyone who reported or fixed a bug (callsign only if they agreed).
   - One short paragraph on what this version is about.
   - Sections by area (Decoding, Waterfall, CAT, Logbook and sync, Premium, Accessibility), each bullet saying what changes for the operator.
   - Reference issues as `(#123)`.
   - Keep the `Full Changelog` link at the end.
   - Use the same wording as the in-app What's New and the App Store "What's New" text.

3. Style rules (checked by `scripts/check_release_notes.py`):
   - American English.
   - No em dashes and no semicolons.
   - The first heading names the version (`# FT Ham 1.3.2`).
   - No `TODO` placeholders left over.

The file is committed with the release commit, so the notes travel with the tag. When the tag is pushed, the Release workflow creates the GitHub Release and uses this file as its body. If the file is missing or names another version, the generated commit list is kept and the workflow warns.

## Building and uploading

The Xcode project, `Assets.xcassets` and `GoogleService-Info.plist` are not in git, so builds are made on the release Mac, not in GitHub Actions.

```bash
scripts/release.sh 1.3.2 28 --dry-run
```

```bash
scripts/release.sh 1.3.2 28
```

The script asks before every step that publishes something. It:

1. Checks that the working tree is clean and `.github/RELEASE_NOTES.md` passes the style check.
2. Creates a detached worktree `../ft_ham-release-b<BUILD>` and copies the three ignored inputs into it.
3. Checks which branch `../ft_ham_premium` is on. If it is not the expected one, it builds against a detached premium worktree instead.
4. Sets the build number and runs the performance benchmarks (see below). A regression stops the release unless you confirm.
5. Archives into `~/Library/Developer/Xcode/Archives` and exports with `destination=upload` to App Store Connect.
6. Zips the dSYMs next to the archive.

## Performance benchmarks

Every release is benchmarked before it is archived, so a feature that slows the app down is caught before it ships.

`scripts/release.sh` runs `scripts/benchmark.sh` on the release worktree. It:

1. Runs `PipelinePerformanceTests` on the default simulator: FT8 and FT4 decode of a busy synthetic slot, `MessageProcessor` on a busy batch, and any recorded WAVs in `ft8_hamTests/Performance/Fixtures/`.
2. Writes the medians to `benchmarks/<version>-<build>.json`: wall clock and CPU in ms, peak memory in kB, plus the commit, host CPU, Xcode, simulator model and iOS version.
3. Compares them with the newest earlier file taken on the same machine. Wall clock or peak memory more than 20% worse (and more than 1 ms or 5 MB) is a regression. CPU time is shown but never blocks.

Commit the new `benchmarks/*.json` on the release branch. It is the baseline for the next release.

Run it by hand to check a branch before it reaches a release:

```bash
scripts/benchmark.sh 1.3.3 0 --project-root .
```

Then delete the `-0` file instead of committing it. Other options: `--simulator <udid>` (or `FTHAM_BENCH_SIMULATOR`), `--threshold 0.3`, `--report-only`.

When a regression is real and accepted (a feature that is worth the cost), confirm at the prompt and say so in the release commit. `--skip-benchmark` skips the step entirely, for example when the simulator is broken.

Numbers only compare on the same machine. After changing Mac, Xcode or the simulator's iOS version, the first release just records a new baseline.

The benchmarks measure the decode path on a fast host. How the app performs on operators' phones comes from MetricKit (`Slot Decode` and `Slot Pipeline` signposts) and the Xcode Organizer.

## Tagging

Once Apple approves the build and the branch is merged (a release into `main` and `develop`, a hotfix into `main` and the open release, or `develop` if none):

```bash
scripts/tag_release.sh 1.3.2 --premium-ref <premium sha printed by release.sh> --dry-run
```

It checks that `VERSION` and the notes on `main` match, creates annotated tags in both repositories, and asks before pushing them. Pushing the app tag starts the Release workflow.

If the export fails with "Failed to Use Accounts", sign in again under Xcode Settings, Accounts, and rerun with `--export-only`. If App Store Connect rejects the build number, bump it and run again.

## Community posts

The forum is [GitHub Discussions](https://github.com/pablots25/ft_ham/discussions). Every version gets a post there.

| When | Category | What to post |
|----|----|----|
| A version is live on the App Store | Announcements | `FT Ham X.Y.Z is out` |
| A TestFlight beta needs testers | Announcements | `FT Ham X.Y.Z beta`, with what to test and the public TestFlight link |
| An idea from the forum ships | The idea's own thread | A reply naming the version it ships in |
| A bug is fixed | Its issue or Q&A thread | A reply naming the version with the fix, after it is live |
| A serious problem affects many operators | Announcements | What happens, a workaround, and a reply when it is fixed |

### Announcing a version

Post it once the version can be downloaded, not when Apple approves it or the tag is pushed. Features still off in Remote Config are left out until they are on.

1. Write the post from `.github/RELEASE_NOTES.md`: 3 to 6 highlights, not the whole list. Use this template:

   ```markdown
   FT Ham X.Y.Z is on the [App Store](https://apps.apple.com/app/id6755367558). The highlights:

   - **Area**: what changes for the operator

   [Full release notes](https://github.com/pablots25/ft_ham/releases/tag/X.Y.Z)

   Thank you to everyone who sent feedback. Tell me how it works for you below.
   ```

   The release notes style rules apply. No callsigns or names without permission.

2. Pablo reads and approves the text. Posts are public and go out under his name, and watchers get an email.

3. Check that the version is not announced yet, then save the text in `post.md` and publish it:

   ```bash
   gh api graphql -f query='{repository(owner:"pablots25",name:"ft_ham"){discussions(first:20){nodes{title url}}}}'
   ```

   ```bash
   gh api graphql -F body=@post.md -f title='FT Ham X.Y.Z is out' -f query='mutation($title:String!,$body:String!){createDiscussion(input:{repositoryId:"REPO_ID",categoryId:"CATEGORY_ID",title:$title,body:$body}){discussion{url}}}'
   ```

   The Announcements category id is `DIC_kwDOQpBaE84DNJCE`. Print the repository id, and the ids of the other categories, with:

   ```bash
   gh api graphql -f query='{repository(owner:"pablots25",name:"ft_ham"){id discussionCategories(first:20){nodes{id name}}}}'
   ```

4. Look through Ideas, Q&A and the open issues for threads this version resolves, and reply to them.
5. The welcome post stays pinned. Pin an announcement only when operators must see it, in the website (the API cannot pin).

## GitHub Actions

| Workflow | When | What |
|----|----|----|
| `ci.yml` | Pull requests and pushes to `develop` and `main` | String catalog check, release notes style, premium import guard, script unit tests, shell and workflow lint |
| `release.yml` | A pushed `X.Y.Z` tag, or a manual run | Checks the tag against `VERSION`, runs the strict string check, creates the GitHub Release with the hand-written notes. With `CI_CAN_BUILD`, also runs the unit tests and the benchmarks in report-only mode (hosted runners are too noisy to gate on) |

The string check only warns on pull requests. On a release tag, missing translations or strings still marked `new` stop the release.

## Checklist

- [ ] All fixes merged into `hotfix/X.Y.Z` or `release/X.Y.Z`
- [ ] Unit tests pass locally on the default simulator
- [ ] New features ship with their flag off in Release
- [ ] What's New updated (and flagged items carry their `flag` key)
- [ ] `scripts/bump_version.sh X.Y.Z N`
- [ ] `scripts/release_notes.sh X.Y.Z`, then rewritten by hand
- [ ] `python3 scripts/check_release_notes.py X.Y.Z`
- [ ] `scripts/release.sh X.Y.Z N` (benchmarks, archive and upload)
- [ ] Commit `benchmarks/X.Y.Z-N.json` on the release branch
- [ ] TestFlight smoke test, then submit for review (phased release)
- [ ] After Apple approves: merge into `main` and `develop` (a hotfix: `main` and the open release, or `develop`), then `scripts/tag_release.sh X.Y.Z`
- [ ] Check the GitHub Release page
- [ ] Once it is live on the App Store: announce it in Discussions and reply to the threads it resolves (see Community posts)
