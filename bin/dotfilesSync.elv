#!/usr/bin/env elvish
# Sync my codeberg dotfiles repo back to github

set-env PATH $E:HOME"/.local.share/mise/shims:"$E:HOME"/.pixi/bin:/opt/homebrew/bin:/Users/ian/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:"$E:PATH
cd ~/Code/dotfiles
git status 
ssh-add -v /Users/ian/.ssh/gitrepo2
ssh-add -v /Users/ian/.ssh/gitrepo
echo "SSH keys available: "
ssh-add -l
echo " --- "
git checkout .
git remote -v
git fetch -v --all
git merge codeberg/main
echo (git push origin main)
