#!/bin/bash
# Publica uma versão: confere o CHANGELOG, faz os commits num branch release/vX.Y.Z e abre um PR (a main é protegida:
# só entra por PR com squash, commits assinados e checks verdes, sem exceção para o mantenedor), liga o auto-merge,
# espera o merge, cria a tag no commit que entrou na main e acompanha a Release até o fim (appcast e cask do Homebrew).
#
#   scripts/release.sh 1.2.3 ["tipo(escopo): título do PR"]
#
# Sem título, o PR (que vira o commit na main) se chama "chore(release): 1.2.3".
# Antes: CHANGELOG.md com a seção "## 1.2.3" (renomeie o "## Unreleased"), README e site atualizados.
# Rodar de novo com a mesma versão continua de onde parou (PR já aberto ou já com merge).
# RELEASE_WAIT_MIN muda quanto tempo esperar o merge (padrão: 60 minutos).
set -e
cd "$(dirname "$0")/.."
V=$1; MSG=${2:-"chore(release): $V"}
[ -n "$V" ] || { echo "uso: scripts/release.sh X.Y.Z [\"tipo(escopo): título do PR\"]"; exit 1; }
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "versão inválida: $V (esperado X.Y.Z)"; exit 1; }
T=$'\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
[ ${#MSG} -le 100 ] || { echo "título do commit longo demais: ${#MSG} caracteres (máximo 100)"; exit 1; }
grep -q "^## $V\$" CHANGELOG.md || { echo "CHANGELOG.md não tem a seção ## $V"; exit 1; }
python3 scripts/check-changelog.py
python3 scripts/check-l10n.py

B="release/v$V"
WAIT_MIN=${RELEASE_WAIT_MIN:-60}
HERE=$(git branch --show-current)
[ "$HERE" = main ] || [ "$HERE" = "$B" ] || { echo "rode a partir da main (ou do $B, para continuar); agora: ${HERE:-HEAD solto}"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh sem login: rode gh auth login"; exit 1; }
git fetch -q origin
if git rev-parse -q --verify "refs/tags/v$V" >/dev/null || git ls-remote --exit-code --tags origin "refs/tags/v$V" >/dev/null 2>&1; then
    echo "a tag v$V já existe"; exit 1
fi

# Os commits vão num branch próprio; a main local não muda
[ "$HERE" = "$B" ] || git switch -q -c "$B" 2>/dev/null || git switch -q "$B"
git add Sources Resources Tests build.sh scripts .github Package.swift 2>/dev/null || true
git diff --cached --quiet || git commit -qS -m "$MSG$T"
git add -A docs site README.md CHANGELOG.md CONTRIBUTING.md
git diff --cached --quiet || git commit -qS -m "docs: readme, site content and changelog for $V$T"
STATE=$(gh pr view "$B" --json state -q .state 2>/dev/null || true)
# Merge, nunca rebase: os commits de bump do cask chegam pelo main
if [ "$STATE" != MERGED ] && ! git merge-base --is-ancestor origin/main HEAD; then
    git merge -q -S --no-edit origin/main
fi
if [ "$STATE" != MERGED ] && [ "$(git rev-list --count origin/main..HEAD)" = 0 ]; then
    # Nada a mandar: o CHANGELOG da versão já está na main, então a tag vai direto no topo dela
    git show origin/main:CHANGELOG.md | grep -q "^## $V\$" || { echo "a main não tem a seção ## $V do CHANGELOG"; exit 1; }
    SHA=$(git rev-parse origin/main)
    echo "Nada novo para o PR: a tag vai no topo da main ($(git log -1 --format='%h %s' "$SHA"))"
else
    if [ "$STATE" != MERGED ]; then
        git push -q -u origin "$B"
        if [ "$STATE" != OPEN ]; then
            {
                echo "Release $V. Depois do merge, \`scripts/release.sh\` cria a tag \`v$V\` no commit da main e a Release publica."
                echo
                awk -v v="$V" '/^## /{p = ($2 == v); next} p' CHANGELOG.md
            } | gh pr create --base main --head "$B" --title "$MSG" --body-file - >/dev/null
        fi
        URL=$(gh pr view "$B" --json url -q .url)
        echo "PR: $URL"
        gh pr merge "$B" --auto --squash >/dev/null 2>&1 \
            || gh pr view "$B" --json state -q .state | grep -q MERGED \
            || { echo "não consegui ligar o auto-merge em $URL (o repositório permite auto-merge?)"; exit 1; }
        echo "Esperando os checks e o merge (até $WAIT_MIN min)…"
        START=$(date +%s)
        while :; do
            STATE=$(gh pr view "$B" --json state -q .state 2>/dev/null || echo "?")
            [ "$STATE" = MERGED ] && break
            [ "$STATE" = CLOSED ] && { echo "o PR foi fechado sem merge: $URL"; exit 1; }
            ELAPSED=$(( ($(date +%s) - START) / 60 ))
            if [ "$ELAPSED" -ge "$WAIT_MIN" ]; then
                echo "o PR ainda não entrou depois de $WAIT_MIN min: $URL"
                echo "veja os checks com: gh pr checks $B"
                echo "quando entrar, rode de novo: scripts/release.sh $V${2:+ \"$MSG\"}"
                exit 1
            fi
            # Um check falhou: o auto-merge não vai acontecer
            if gh pr checks "$B" --required --json bucket -q '.[].bucket' 2>/dev/null | grep -qx fail; then
                echo "um check obrigatório falhou: $URL"
                gh pr checks "$B" --required 2>/dev/null | grep -i fail || true
                echo "corrija no $B (git push) e rode de novo: scripts/release.sh $V${2:+ \"$MSG\"}"
                exit 1
            fi
            sleep 30
        done
    fi
    git fetch -q origin
    SHA=$(gh pr view "$B" --json mergeCommit -q .mergeCommit.oid)
    [ -n "$SHA" ] && git merge-base --is-ancestor "$SHA" origin/main \
        || { echo "não achei o commit do merge na origin/main (${SHA:-vazio})"; exit 1; }
    echo "Merge: $(git log -1 --format='%h %s' "$SHA")"
fi
git show "$SHA:CHANGELOG.md" | grep -q "^## $V\$" || { echo "o commit $SHA não tem a seção ## $V do CHANGELOG"; exit 1; }

# Uma Release por vez: duas em paralelo brigam pelo cask e pelo push
until s=$(gh run list -w Release -L1 --json status -q '.[0].status'); [ -z "$s" ] || [ "$s" = completed ]; do sleep 15; done
git tag -a "v$V" -m "Menew $V" "$SHA"
git push -q origin "v$V"
echo "Tag v$V em $(git rev-parse --short "$SHA")"

# A main local acompanha o que entrou; o branch da versão já não serve
git switch -q main
git pull -q --ff-only || echo "a main local divergiu da origin/main: confira com git status (o que era da versão entrou pelo PR)"
git branch -q -D "$B" 2>/dev/null || true
git push -q origin --delete "$B" 2>/dev/null || true

# A Release da tag (às vezes leva alguns segundos para aparecer)
ID=""
for _ in $(seq 1 12); do
    ID=$(gh run list -w Release -b "v$V" -L 1 --json databaseId -q '.[0].databaseId')
    [ -n "$ID" ] && break
    sleep 5
done
[ -n "$ID" ] || { echo "a Release da tag v$V não começou; veja em: gh run list -w Release"; exit 1; }
gh run watch "$ID" --exit-status >/dev/null 2>&1 || true
echo "Release: $(gh run view "$ID" --json conclusion,headBranch -q '.headBranch+" "+.conclusion')"
gh run view "$ID" --log-failed 2>/dev/null | tail -10
echo "appcast: $(curl -sL https://github.com/Quost/menew/releases/latest/download/appcast.xml | grep -o 'shortVersionString>[0-9.]*' | head -1)"
echo "cask: $(gh api repos/Quost/menew/contents/Casks/menew.rb -q .content | base64 -d | grep 'version "')"
git pull -q --ff-only || true
