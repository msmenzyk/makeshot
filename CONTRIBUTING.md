# Contributing to SuperShot

Thanks for your interest in SuperShot. This page explains how to report bugs, suggest features and send changes.

## Code of Conduct

By taking part in this project you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Reporting bugs

1. Check the [open issues](https://github.com/msmenzyk/supershot/issues) first.
2. Open a new issue with the **Bug Report** template, or use **Report a Problem…** in the SuperShot menu: it fills in your app and macOS versions.
3. Add steps to reproduce, what you expected and what happened. A screenshot helps (you know where to get one).

## Suggesting features

Open an issue with the **Feature Request** template and describe the problem it solves.

## Sending changes

1. Fork the repo and create a branch: `feature/…`, `fix/…`, `chore/…` or `docs/…`.
2. Build and test:
   ```sh
   swift test
   make run
   ```
3. Commit with [Conventional Commits](https://www.conventionalcommits.org/): `feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `test:`.
4. Open a pull request against `main` and fill in the template.

## Coding standards

- Follow the existing patterns. [CLAUDE.md](CLAUDE.md) describes the layout and the conventions.
- No broad `catch`. Catch specific errors, or use APIs that report failure as a value.
- New editor shapes go into `Renderer` and `Mark`, with a test in `Tests/SuperShotTests`.
- UI changes: add a screenshot or a short recording to the pull request.

## Questions

Open a [discussion](https://github.com/msmenzyk/supershot/discussions) or write to [mariusz@mtl.dev](mailto:mariusz@mtl.dev).
