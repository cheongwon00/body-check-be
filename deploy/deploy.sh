#!/usr/bin/env bash
# 서버(EC2)에서 실행하는 배포 스크립트. GitHub Actions 가 SSM 으로 이 스크립트를 실행한다.
# 손으로 배포할 때도 쓸 수 있다:  bash ~/app/body-check-be/deploy/deploy.sh
#
# 하는 일: GHCR 에서 최신 이미지를 받아, 바뀐 컨테이너만 새것으로 교체한다.
# (최신 배포 설정을 받는 git pull 은 이 스크립트를 부르기 전에 한다)
set -euo pipefail   # 명령 하나라도 실패하면 바로 멈춘다

# 백엔드와 프런트엔드가 동시에 배포되면 하나가 끝날 때까지 기다린다 (같이 실행되면 꼬일 수 있다).
exec 9>/tmp/body-check-deploy.lock
flock 9

cd "$(dirname "$0")"
COMPOSE="docker compose -f compose.prod.yaml"

echo "== 최신 이미지 받기"
$COMPOSE pull app web

echo "== 바뀐 컨테이너 교체"
# --no-build: 서버에서 이미지를 만들지 않고, 방금 받은 이미지를 쓴다.
$COMPOSE up -d --no-build --remove-orphans

echo "== 쓰지 않는 옛 이미지 정리 (디스크 공간 확보)"
docker image prune -f

echo "== 현재 상태"
$COMPOSE ps
