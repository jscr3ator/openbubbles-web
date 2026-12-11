#!/bin/bash
set -eu
cd -- "$(dirname -- "$0")"
export PATH="$PATH:/usr/local/bin:$HOME/.docker/bin:/Applications/Docker.app/Contents/Resources/bin"

if ! docker info >/dev/null 2>&1; then
  echo "Start Docker Desktop, wait until it is running, then open this file again."
  echo "Download Docker Desktop at https://www.docker.com/products/docker-desktop/"
  read -r -p "Press Return to close." _
  exit 1
fi

echo "Starting OpenBubbles Web. The first build can take several minutes."
if ! docker compose up --build --detach --wait; then
  echo "Startup failed. Check the error above. If port 8741 is busy, see docs/guide.md."
  read -r -p "Press Return to close." _
  exit 1
fi
address=$(docker compose port inbox 8741)
echo "Ready at http://$address"
open "http://$address" || echo "Open the address above in your browser."
read -r -p "Need to see your private server key? [y/N] " answer
if [[ "$answer" == [yY] ]]; then
  echo "Keep this key private. Anyone with it can access your messages."
  docker compose exec -T inbox cat /data/access-key
  echo
fi
echo "For another device, open Settings in the inbox and select Connect another device."
read -r -p "Press Return to close. Docker will keep the inbox running." _
