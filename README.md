# 🩸 HozvikCloud CLI

One single bash file for [Pterodactyl Panel](https://github.com/pterodactyl/panel) + [Wings](https://github.com/pterodactyl/wings): install, Google Drive backup/restore, auto-backup every 6h, background jobs, health doctor. White background, blood look.

## Install
```bash
curl -fsSL https://hozvikcloud.vercel.app/hozvikcloud.sh -o hozvikcloud.sh
sudo bash hozvikcloud.sh --install-self
hozvikcloud
```

## Commands
`--panel` `--wings` `--both` `--status` `--doctor` `--logs` `--config`
`--install-panel` `--install-wings` `--install-both` `--install-self` `--version`

Panel/Wings install uses `bash <(curl -s https://pterodactyl-installer.se)`.
Backups go to Google Drive via rclone: `gdrive:Panelbackup/Panel` and `gdrive:Panelbackup/node1/<hostname>`.

By Pawan Kumar (Its2Pawan) — https://www.its2pawan.online
