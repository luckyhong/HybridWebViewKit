## Summary

<!-- What does this change and why? Link the related issue, e.g. "Closes #123". -->

## Checklist

- [ ] Tests cover the change, and `scripts/test.sh` passes locally
- [ ] `python3 scripts/check_package.py` and `swiftlint lint --strict` pass
- [ ] Public API has `///` documentation; DocC articles are updated if behavior changed
- [ ] New or changed public features: the Example app has a demo for them (added or updated in
      `Example/HybridWebDemo`, listed in `Example/README.md`), and it builds
- [ ] `CHANGELOG.md` has an entry under `[Unreleased]` (breaking changes called out)
- [ ] JavaScript changes: bundle rebuilt with `node JavaScript/scripts/build.mjs` and types updated
- [ ] No real user data, tokens or production URLs in code, tests or fixtures
