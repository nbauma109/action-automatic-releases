# GitHub Automatic Releases

This action simplifies the GitHub release process by automatically uploading assets, generating changelogs, handling pre-releases, and so on.

## Contents

1. [Usage Examples](#usage-examples)
1. [Supported Parameters](#supported-parameters)
1. [Event Triggers](#event-triggers)
1. [Versioning](#versioning)
1. [How to get help](#how-to-get-help)
1. [License](#license)

> **NOTE**: This is a rewrite of [marvinpinto/action-automatic-releases](https://github.com/marvinpinto/action-automatic-releases), which is no longer maintained. It has the same inputs and outputs, and it is a composite action written in bash (see [How it works](#how-it-works)), without a bundled `dist/`.

## Usage Examples

### Automatically generate a pre-release when changes land on master

This example workflow will kick in as soon as changes land on `master`. After running the steps to build and test your project:

1. It will create (or replace) a git tag called `latest`.
1. Generate a changelog from all the commits between this, and the previous `latest` tag.
1. Generate a new release associated with the `latest` tag (removing any previous associated releases).
1. Update this new release with the specified title (e.g. `Development Build`).
1. Upload `LICENSE.txt` and any `jar` files as release assets.
1. Mark this release as a `pre-release`.

You can see a working example of this workflow over at [marvinpinto/actions](https://github.com/marvinpinto/actions/releases/tag/latest).

```yaml
---
name: "pre-release"

on:
  push:
    branches:
      - "master"

jobs:
  pre-release:
    name: "Pre Release"
    runs-on: "ubuntu-latest"

    steps:
      # ...
      - name: "Build & test"
        run: |
          echo "done!"

      - uses: "marvinpinto/action-automatic-releases@latest"
        with:
          repo_token: "${{ secrets.GITHUB_TOKEN }}"
          automatic_release_tag: "latest"
          prerelease: true
          title: "Development Build"
          files: |
            LICENSE.txt
            *.jar
```

### Create a new GitHub release when tags are pushed to the repository

Similar to the previous example, this workflow will kick in as soon as new tags are pushed to GitHub. After building & testing your project:

1. Generate a changelog from all the commits between this and the previous [semver-looking](https://semver.org/) tag.
1. Generate a new release and associate it with this tag.
1. Upload `LICENSE.txt` and any `jar` files as release assets.

Once again there's an example of this over at [marvinpinto/actions](https://github.com/marvinpinto/actions/releases/latest).

```yaml
---
name: "tagged-release"

on:
  push:
    tags:
      - "v*"

jobs:
  tagged-release:
    name: "Tagged Release"
    runs-on: "ubuntu-latest"

    steps:
      # ...
      - name: "Build & test"
        run: |
          echo "done!"

      - uses: "marvinpinto/action-automatic-releases@latest"
        with:
          repo_token: "${{ secrets.GITHUB_TOKEN }}"
          prerelease: false
          files: |
            LICENSE.txt
            *.jar
```

## Supported Parameters

| Parameter               | Description                                                | Default  |
| ----------------------- | ---------------------------------------------------------- | -------- |
| `repo_token`\*\*        | GitHub Action token, e.g. `"${{ secrets.GITHUB_TOKEN }}"`. | `null`   |
| `draft`                 | Mark this release as a draft?                              | `false`  |
| `prerelease`            | Mark this release as a pre-release?                        | `true`   |
| `automatic_release_tag` | Tag name to use for automatic releases, e.g `latest`.      | `null`   |
| `title`                 | Release title; defaults to the tag name if none specified. | Tag Name |
| `files`                 | Files to upload as part of the release assets.             | `null`   |
| `format_release_notes`  | Format the changelog as described in [Release notes](#release-notes). | `true`   |
| `pom_file`              | `pom.xml` whose `test`-scoped dependencies go under *Test dependencies*; ignored if absent. | `pom.xml` |

## Release notes

The changelog leaves out the `[skip ci]` commits of bots (a bot account, or a login ending in `-bot`), unless they have a breaking change.

The changelog is formatted by the action itself (the former `nbauma109/release-notes` post-processing script, no separate workflow needed). It is deterministic: no LLM is involved.

- The sections classified from the conventional commit type (`Features`, `Bug Fixes`, `Code Refactoring`, `Continuous Integration`, ...) are kept, each with an icon; any other section gets a default icon.
- The commits without a type (`## Commits`) are classified into *Features & highlights*, *Bug fixes*, *Improvements*, *Dependencies* (runtime, test, Maven plugins, GitHub actions), *Chores & Maintenance*, *Build & Packaging* and *Documentation*. A commit joins the section of the same kind if the changelog already has one.
- Maven release, `[update version]` and merge commits are left out.
- Every bullet has the same shape, `Subject #12 (author)`: no commit hash, a capital unless it starts with a name, and long hashes of versions shortened.
- The bumps of the same dependency are merged into `Bump <artifact> from <min> to <max>`. If a commit does not tell the versions, they are read from the title of its pull request.
- Every bullet links each pull request once.

Set `format_release_notes: false` to keep the changelog as generated.

## How it works

The action is a composite action: `action.yml` runs `src/main.sh`, which uses small libraries in `src/lib/`:

| File | Role |
| ---- | ---- |
| `main.sh` | Reads the inputs, finds the release tag and the previous one, then creates the release and uploads the files. |
| `lib/github.sh` | Every call to the GitHub API, made with the GitHub CLI (`gh`). |
| `lib/semver.sh` | Semantic versions, to find the previous release tag. |
| `lib/changelog.sh` | Reads the commits as [conventional commits](https://www.conventionalcommits.org) and writes the changelog. |
| `lib/release_notes.sh` | Formats the changelog, as described in [Release notes](#release-notes). |
| `lib/upload.sh` | Expands the patterns of `files` and uploads the matches. |

It needs `bash` (3.2 or later), `gh` and `jq`, which the GitHub-hosted runners have. A `**` in the patterns of `files` needs bash 4 (Linux runners, Git Bash on Windows).

The tests run without any network access, against a fake `gh`: `tests/run.sh`.

## Outputs

The following output values can be accessed via `${{ steps.<step-id>.outputs.<output-name> }}`:

| Name                     | Description                                            | Type   |
| ------------------------ | ------------------------------------------------------ | ------ |
| `automatic_releases_tag` | The release tag this action just processed             | string |
| `upload_url`             | The URL for uploading additional assets to the release | string |

### Notes:

- Parameters denoted with `**` are required.
- The `files` parameter supports multi-line shell glob patterns, one per line, see repository examples.

## Event Triggers

The GitHub Actions framework allows you to trigger this (and other) actions on _many combinations_ of events. For example, you could create specific pre-releases for release candidate tags (e.g `*-rc*`), generate releases as changes land on master (example above), nightly releases, and much more. Read through [Workflow syntax for GitHub Actions](https://help.github.com/en/articles/workflow-syntax-for-github-actions) for ideas and advanced examples.

## Versioning

Every commit that lands on master for this project triggers an automatic build as well as a tagged release called `latest`. If you don't wish to live on the bleeding edge you may use a stable release instead. See [releases](../../releases/latest) for the available versions.

```yaml
- uses: "marvinpinto/action-automatic-releases@<VERSION>"
```

## How to get help

The main [README](https://github.com/marvinpinto/actions/blob/master/README.md) for this project has a bunch of information related to debugging & submitting issues. If you're still stuck, try and get a hold of me on [keybase](https://keybase.io/marvinpinto) and I will do my best to help you out.

## License

The source code for this project is released under the [MIT License](/LICENSE). This project is not associated with GitHub.
