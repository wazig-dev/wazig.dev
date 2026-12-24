#!/bin/sh
# Lets git push from a workflow, with GH_TOKEN and the name GitHub gives bots.
set -eu
gh auth setup-git
git config --global user.name 'github-actions[bot]'
git config --global user.email '41898282+github-actions[bot]@users.noreply.github.com'
