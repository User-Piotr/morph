# Releasing

Machines follow the `stable` branch, not `main`. `stable` moves only when a
release is cut, and nothing else writes to it. The commands below publish; run
them yourself.

## Cut a release

1. On a branch, bump `version` in the `plugin.json` of every plugin that changed
   since the last release. Plugin versions follow the plugin, not the release, so
   they differ from `vX.Y.Z` and from each other. CI fails a pull request that
   changes a plugin without bumping it relative to `origin/stable`.
2. Merge the pull request to `main`.
3. Tag the merge commit and fast-forward `stable` to it:

   ```bash
   git fetch origin
   git tag vX.Y.Z origin/main
   git push origin vX.Y.Z
   git push origin vX.Y.Z:refs/heads/stable   # fast-forward only; rejected otherwise
   ```

4. Switch the clone to the same tag, so the policy files and guards that
   `install.sh` links into `~/.claude` match the plugins:

   ```bash
   git fetch --tags && git switch --detach vX.Y.Z
   ```
5. Run `./install.sh`. It runs `claude plugin update` for both plugins itself.
   Check that both versions in `installed_plugins.json` match the
   `plugin.json` files:

   ```bash
   jq -r '.plugins | to_entries[] | select(.key | endswith("@morph")) | "\(.key) \(.value[0].version)"' \
     ~/.claude/plugins/installed_plugins.json
   ```

## Branch protection

Protect `stable`: restrict pushes to the release owner, and block force pushes
and deletion. The release step above is a fast-forward push by that owner, so
"no direct pushes at all" would reject every release and freeze the channel.
