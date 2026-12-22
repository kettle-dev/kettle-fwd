# kettle-fwd Plan

## Goal

When a gem has been forked and renamed (e.g. `ruby-openid` → `ruby-openid2`), and the two
later reconverge, one becomes **canonical** and the other becomes a **fwd gem**: a thin
wrapper that installs and loads the canonical gem.

kettle-fwd scaffolds and maintains fwd gems. It is the second consumer of `ast-template`
(after `kettle-jem`), so shared templating machinery moves into `ast-template` as needed.

## Decisions

- **Location:** the fwd gem lives in a subdirectory of the canonical repo's default branch:
  `fwd/<fwd-gem-name>/`. Not a branch, not a separate repo.
- **Config:** canonical repo root `.kettle/fwd.yml`, with a `fwd:` map (one entry per
  `fwd/<name>/` gem). The parent owns its forwarders; nested gems carry no tool config.
  Canonical gem name/entrypoint come from the root gemspec. kettle-fwd is part of kettle-dev,
  not StructuredMerge, so its files live in `.kettle/`, not `.structuredmerge/`.
- **Lock:** canonical repo root `.kettle/fwd.lock`.
- **Tags:** prefixed for the fwd gem: `<fwd-gem-name>/vX.Y.Z`. The canonical gem keeps `vX.Y.Z`.
- **Direction-agnostic:** config names which gem is canonical; nothing assumes "non-2 wins".
- **Minimal fwd gem:** no kettle-jem dev toolchain inside `fwd/<name>/`. Canonical repo CI covers it.

## What a fwd gem contains

- `<fwd>.gemspec`
  - `add_dependency "<canonical>", "~> <canonical major>.<minor>"`
  - `post_install_message` (default on, configurable) suggesting:
    `bundle remove <fwd> && bundle add <canonical>`
  - `source_code_uri` → `tree/<default-branch>/fwd/<fwd>`
  - metadata noting the canonical gem
- `lib/<fwd>.rb` → `require "<canonical entrypoint>"`
- Require-path shims: one per require path the fwd gem's last real release shipped,
  **excluding any path the canonical gem also ships** (see Hazards).
- Executable wrappers for executables the last real release shipped.
- Optional namespace aliases (`Old = New`), only when namespaces differ.
- Optional runtime deprecation warning (default off), via
  `Warning.warn(msg, category: :deprecated)` (implemented; older Rubies use `warn`).
- `README.md`, `CHANGELOG.md`, `LICENSE*` (copied from canonical), one smoke spec.

## Config sketch

```yaml
fwd_gem: ruby-openid2
canonical_gem: ruby-openid
canonical_requirement: "~> 3.2"
canonical_entrypoint: openid          # require path
namespaces: []                        # e.g. [{from: "Omniauth::JWT2", to: "Omniauth::JWT"}]
require_paths: auto                   # auto = from fwd gem's last real release
executables: auto
post_install_message: true
runtime_warning: false
tag_prefix: "ruby-openid2/"
```

## Commands

- `kettle-fwd plan`: dry-run; prints writes, deletes, and diffs.
- `kettle-fwd apply`: writes files and the lock.
- `kettle-fwd check`: CI drift check; fails when files differ from the lock.

## Pipeline

1. **Resolve facts:** load config; fetch the fwd gem's last real release from RubyGems
   (files, executables, require paths); read the canonical gemspec in the repo root
   (name, version, files, namespace).
2. **Validate:** no require-path overlap between shims and canonical files; namespace
   alias targets exist; canonical requirement matches the canonical version (implemented).
3. **Render:** templates via `Ast::Template::TokenApplication` (namespace `KF|`).
4. **Plan:** `Ast::Template::Strategies` per file:
   - `accept_template`: shims, `lib/<fwd>.rb`, bin wrappers
   - `merge`: gemspec, README, CHANGELOG
   - prune: stale files under `fwd/<fwd>/lib`
5. **Apply and report:** write, delete, update the lock, and print the report.

## Hazards

1. **Duplicate require paths across gems.** If both gems ship `lib/openid.rb`, which one
   loads depends on activation order. The fwd gem must only ship paths unique to itself.
2. **Dependency chains.** Canonical gems must depend on canonical gems
   (`rack-openid` → `ruby-openid`), never on fwd gems. Migrate leaves first.
3. **Version ordering.** The canonical release must have a version greater than the fwd gem's
   last real release, so users on old versions see an upgrade.
4. **Namespace aliasing.** It doesn't cover deep `require`s (shims do), it changes
   `Module#name`, and it can clobber the canonical gem when names nest or overlap.
   Keep it opt-in.
5. **"Best code" must win.** Before flipping, check every branch, open PR, and the upstream
   for work missing from the branch being made canonical.
6. **Clean-install check.** Build both gems and install them into an empty gem home on the
   newest Ruby. The test bundle hides missing runtime deps (ruby-openid needed `logger`,
   `rexml`, and a `CGI.parse` replacement on Ruby 4.0). `kettle-fwd check` should do this.
7. **Unreleased canonical deps.** Downstream flips must test against unreleased canonical
   gems (nomono sibling paths) and must not commit lockfiles with local paths.
8. **Re-templating can undo flip edits.** kettle-jem 8.0.2 dropped ruby-openid's README note,
   guessed `sig/<gem name>.rbs` instead of the entrypoint path, and committed a lockfile with a
   local-build checksum. Diff every retemplate against the flip commit.
9. **README is template-managed.** Only `Synopsis`, `Configuration`, and `Basic Usage` survive
   kettle-jem; put migration notes in Synopsis.
10. **Two templaters, one repo.** kettle-jem templates the canonical root; kettle-fwd owns
   `fwd/<name>/`. Keep kettle-jem out of `fwd/` until ast-template has an ownership model.

## Extract from kettle-jem into ast-template

In order of need:

1. **Config loading:** (done: #202 + #203, ships in ast-template 8.0.3 / kettle-jem 8.0.4;
   PR: https://github.com/structuredmerge/structuredmerge-ruby/pull/202,
   `Ast::Template::ToolConfig`) per-tool path plus legacy path, safe YAML, validation, defaults
   (`kettle_jem_config`, `kettle_jem_config_path`, `validate_kettle_jem_config!`).
2. **Write/delete planning and reporting:** `WriteIntent`, `FileWorkUnit`, file outcome
   payloads, `TemplatingReport`, stale-file cleanup.
3. **Lock and checksums:** `TemplateLock`, `TemplateChecksums`, `ChecksumMode`.
4. **Gemspec facts and merge:** `GemSpecReader`, `gemspec_dependency_records`, and related
   helpers. These are Ruby-specific; they may belong next to `ruby-merge`/`prism-merge`
   rather than in ast-template.
5. **Small helpers:** `classify_namespace`, `RubyGemsResolver`, `DecisionPolicy`.
6. **Later:** the plugin registry, and a file/region ownership model for multiple templaters.

Rule: kettle-jem behavior must not change during extraction; its specs stay green.

Shared release tooling (not kettle-fwd) also needs: prefixed tags, and building and
releasing a gem from a subdirectory.

## Validation pairs

Migration order is driven by dependencies: ruby-openid → rack-openid → omniauth-jwt.

### 1. ruby-openid (canonical) / ruby-openid2 (fwd)

State (2026-12-12):
- RubyGems: `ruby-openid` 2.9.2 (2019), `ruby-openid2` 3.1.0 (2024).
- Repo `ruby-openid/ruby-openid2` is the live code. `ruby-openid/ruby-openid` redirects to it.
  `openid/ruby-openid` is archived.
- Same namespace (`OpenID`). `ruby-openid2` already ships a `lib/ruby-openid.rb` shim.

Status (2026-12-16): the repo was renamed to `ruby-openid/ruby-openid`.
[PR #70](https://github.com/ruby-openid/ruby-openid/pull/70) (canonical rename, hand-written
forwarder, and Ruby 4.0 fix), [#73](https://github.com/ruby-openid/ruby-openid/pull/73)
(root config), and [#74](https://github.com/ruby-openid/ruby-openid/pull/74) (regenerated
forwarder) are merged. RubyGems still lists `ruby-openid` 2.9.2 and `ruby-openid2` 3.1.0;
the planned releases have not yet shipped.

Runbook:
1. Rename the repo `ruby-openid2` → `ruby-openid` (keeps stars, issues, history).
2. Rename the gemspec to `ruby-openid`; keep `lib/ruby-openid2.rb` out of the canonical gem.
3. Release `ruby-openid` 3.2.0.
4. `kettle-fwd apply` in `fwd/ruby-openid2/`; release `ruby-openid2` 3.2.0
   (`~> 3.2`) with tag `ruby-openid2/v3.2.0`.

### 2. rack-openid (canonical) / rack-openid2 (fwd)

State before the migration:
- RubyGems: `rack-openid` 1.4.2 (2014), `rack-openid2` 2.0.3 (2024).
- `ruby-openid/rack-openid@master` is a stale copy of rack-openid2 (gemspec name is still
  `rack-openid2`, not kettle-jem templated). `ruby-openid/rack-openid2@main` is current.
- Same namespace (`Rack::OpenID`).

Status (2026-12-16): [PR #7](https://github.com/ruby-openid/rack-openid/pull/7) (canonical
rename and forwarder), [#8](https://github.com/ruby-openid/rack-openid/pull/8) (regenerated
forwarder), and [#9](https://github.com/ruby-openid/rack-openid/pull/9) (retemplate) are
merged. [#10](https://github.com/ruby-openid/rack-openid/pull/10) removed the empty `REEK`.
The default branch is `master`. RubyGems still lists `rack-openid` 1.4.2 and `rack-openid2`
2.0.3; the planned releases have not yet shipped.

Runbook:
1. Bring `rack-openid@master` up to `rack-openid2@main`.
2. Rename the gem to `rack-openid`; depend on `ruby-openid ~> 3.2`.
3. Release `rack-openid` 2.1.0.
4. Add `fwd/rack-openid2/`; release `rack-openid2` 2.1.0. Archive the `rack-openid2` repo
   with a README pointer.

### 2b. rots (dev dependency of rack-openid)

The published `rots` 1.0.0 (the test OpenID server) depends on `ruby-openid2 ~> 3.1`. Until an
updated rots depending on `ruby-openid ~> 3.2` is released, rack-openid's test bundle loads both `ruby-openid` and
`ruby-openid2`, which both ship `lib/openid.rb` (Hazard 1). Release a rots update before or
with rack-openid 2.1.0. [PR #20](https://github.com/ruby-openid/rots/pull/20) (rots 1.1.0)
is merged, and rack-openid requires `rots ~> 1.1`; RubyGems still lists rots 1.0.0.

### 3. omniauth-jwt (canonical) / omniauth-jwt2 (fwd)

State:
- RubyGems: `omniauth-jwt` 0.0.2 (2013), `omniauth-jwt2` 1.0.1 (2026).
- `omniauth/omniauth-jwt@main` is already a hand-made fwd gem pointing the *wrong* way
  (depends on `omniauth-jwt2`, unreleased 0.1.0).
- Namespaces differ: real code is `Omniauth::JWT2`, with `Omniauth::JWT` as an alias.

Runbook:
1. Move the code from omniauth-jwt2 into omniauth-jwt; make `Omniauth::JWT` the real module.
2. Release `omniauth-jwt` 1.1.0.
3. Add `fwd/omniauth-jwt2/` with namespace alias `Omniauth::JWT2 = Omniauth::JWT`;
   release `omniauth-jwt2` 1.1.0. Archive the `omniauth-jwt2` repo.

Side note: omniauth's real namespace is `OmniAuth`; a top-level `Omniauth` is odd.
Fixing that is breaking, so keep it out of this migration.

### Re-template guard (kettle-jem versions)

- kettle-jem 8.0.3: fixes the license-link and RBS-path bugs found in the ruby-openid flip.
- https://github.com/structuredmerge/structuredmerge-ruby/pull/201 (merged) declares `nomono`
  in `Appraisal.root.gemfile` ungated; nomono needs Ruby >= 3.2, so Ruby 2.7-3.1 lanes fail to
  resolve. https://github.com/structuredmerge/structuredmerge-ruby/pull/204 (merged) gates it.
- ruby-openid, rack-openid and rots run Ruby 2.7-3.1 lanes: only re-template them with a
  kettle-jem release that includes #204 (not one with #201 alone).

## Milestones

1. Flip ruby-openid by hand, including a hand-written `fwd/ruby-openid2/`. This is the
   reference output kettle-fwd must reproduce.
2. Extract config loading, write/delete planning, and lock into ast-template
   (kettle-jem specs green).
3. kettle-fwd `plan`/`apply`/`check` reproduce milestone 1's fwd gem exactly.
4. rack-openid and omniauth-jwt via kettle-fwd (omniauth-jwt exercises namespace aliases).
5. Ownership model in ast-template, if kettle-jem and kettle-fwd collide in practice.
