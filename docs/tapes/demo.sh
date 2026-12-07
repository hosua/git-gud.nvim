#!/usr/bin/env bash
# Build the hermetic demo for the tapes under /tmp/git-gud-demo: copies of
# git-gud.nvim, lazydiff.nvim, popup.nvim, plenary.nvim and gitsigns.nvim (so no
# home path shows in :checkhealth), a bin/ with only the tools nvim needs, and a
# fixture clone of a throwaway bare remote. Usage: demo.sh <git-gud-repo> <submodules-dir>
set -euo pipefail
repo=$1 subs=$2
d=/tmp/git-gud-demo
rm -rf "${d}"
mkdir -p "${d}/bin" "${d}/data" "${d}/config" "${d}/state" "${d}/cache"
cp -rL "${repo}" "${d}/git-gud.nvim"
rm -rf "${d}/git-gud.nvim/.git"
for p in lazydiff.nvim popup.nvim plenary.nvim gitsigns.nvim; do
    src="${subs}/${p}"
    [ -d "${src}" ] || src="${subs}/${p%.nvim}.vim"
    cp -rL "${src}" "${d}/${p}"
    rm -rf "${d}/${p}/.git"
done
for b in nvim git sh env bash lazydiff ssh uname date sleep cat; do
    if p=$(command -v "${b}"); then ln -sf "${p}" "${d}/bin/${b}"; fi
done
bash "${repo}/tests/live/lib/fixture.sh" "${d}"
cp "${repo}/docs/tapes/init.lua" "${d}/init.lua"
: >"${d}/opened.log"
