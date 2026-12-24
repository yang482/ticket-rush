#!/usr/bin/env bash
# 방금 GHCR에 올린 이미지로 newTag를 바꾸는 PR을 만든다. 병합(배포)은 사람이 한다.
# 아직 병합하지 않은 태그 PR이 있으면 새로 만들지 않고 최신 태그로 바꾼다.
# main의 이미지 업로드가 끝난 뒤 ci.yml이 실행한다. GITHUB_SHA, GITHUB_REPOSITORY, GH_TOKEN이 필요하다.
set -euo pipefail

BRANCH=cicd/live-tag
FILE=infra/live/kustomization.yaml
NEW=${GITHUB_SHA::7}

git fetch -q origin main
# 이 커밋보다 새로운 앱 변경이 main에 있으면 그 커밋의 실행에 맡긴다. 늦게 끝난 실행이 옛 태그로 덮어쓰지 않게 한다.
# 제외하는 경로는 ci.yml의 paths-ignore와 같다
if ! git diff --quiet "$GITHUB_SHA" origin/main -- . ':(exclude)*.md' ':(exclude)load-test' ':(exclude)infra'; then
  echo "main에 더 새로운 앱 변경이 있어 건너뜀"
  exit 0
fi

git checkout -q -B "$BRANCH" origin/main
OLD=$(sed -n 's/^ *newTag: *//p' "$FILE")
if [ "$OLD" = "$NEW" ]; then
  echo "이미 ${NEW}를 배포하도록 되어 있음"
  exit 0
fi
sed -i.bak "s/^\( *newTag:\).*/\1 $NEW/" "$FILE" && rm "$FILE.bak"
# newTag 한 줄만 바뀌어야 한다
[ "$(git diff --numstat | cut -f1,2)" = "$(printf '1\t1')" ]

TITLE="chore: 서버에 배포할 이미지를 ${NEW}로 변경"
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git commit -q -m "$TITLE" -- "$FILE"
git push -q --force origin "$BRANCH"

BODY="서버에 배포할 이미지를 \`$OLD\`에서 \`$NEW\`로 바꾼다.

- 바뀌는 내용: https://github.com/$GITHUB_REPOSITORY/compare/$OLD...$NEW
- **병합하면 Argo CD가 약 3~4분 안에 배포한다.**
- 되돌리려면 병합한 뒤 이 PR을 Revert한다.

main에 이미지가 올라가면 GitHub Actions가 만든다. 병합하기 전에 새 이미지가 올라오면 이 PR의 태그가 바뀐다."

# 외부 포크에 같은 이름의 브랜치가 있을 수 있어 이 리포의 PR만 찾는다
PR=$(gh pr list --head "$BRANCH" --base main --state open --json number,isCrossRepository \
  --jq '[.[] | select(.isCrossRepository | not)][0].number // empty')
if [ -n "$PR" ]; then
  gh pr edit "$PR" --title "$TITLE" --body "$BODY"
else
  gh pr create --base main --head "$BRANCH" --title "$TITLE" --body "$BODY"
fi
