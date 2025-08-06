#!/bin/bash
set -e

echo "[+] Starting Ubuntu system hardening script..."
echo "[+] This script requires root privileges. Please run as root or with sudo."
echo "[+] Ensure you have a backup of your system before proceeding."
if [[ $EUID -ne 0 ]]; then
    echo "This script must be run as root" 1>&2
    exit 1
fi

if ! grep -q "Ubuntu" /etc/os-release; then
    echo "This script is intended for Ubuntu systems only." 1>&2
    exit 1
fi

echo "[+] Updating & Installing essential packages..."
apt update && apt upgrade -y
apt install -y cockpit clamav clamav-daemon ufw rkhunter usbguard lynis fail2ban \
               apparmor apparmor-utils auditd prometheus ssh

echo "[+] Configure SSH on port 9001 and harden..."
sed -i 's/#Port 22/Port 9001/' /etc/ssh/sshd_config
sed -i 's/#PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config
sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
systemctl restart sshd

echo "[+] Configure Fail2Ban..."
cat <<EOF > /etc/fail2ban/jail.local
[sshd]
enabled = true
port = 9001
logpath = %(sshd_log)s
backend = systemd
maxretry = 3
bantime = 1h
EOF
systemctl enable --now fail2ban

echo "[+] Configure UFW..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 9001/tcp     # SSH
ufw allow 9090/tcp     # Cockpit
ufw enable

echo "[+] Configure RKHunter..."
rkhunter --update
rkhunter --propupd
rkhunter --check --sk

echo "[+] Configure USBGuard..."
systemctl enable --now usbguard
usbguard generate-policy > /etc/usbguard/rules.conf
chown root:root /etc/usbguard/rules.conf
chmod 600 /etc/usbguard/rules.conf
systemctl restart usbguard

echo "[+] ClamAV setup..."
systemctl stop clamav-freshclam
freshclam
systemctl start clamav-freshclam
systemctl enable clamav-daemon

echo "[+] Install Prometheus..."
# Prometheus will just be installed but not configured
systemctl enable --now prometheus

echo "[+] Lock root login to local-only access..."
echo 'auth required pam_securetty.so' >> /etc/pam.d/login
echo "pts/0" > /etc/securetty
echo "tty1" >> /etc/securetty  # HDMI terminal

echo "[+] Locking down sudoers..."
echo "%sudo ALL=(ALL:ALL) ALL" > /etc/sudoers.d/00_sudoers
chmod 440 /etc/sudoers.d/00_sudoers

echo "[+] Tighten AppArmor..."
aa-enforce /etc/apparmor.d/* || true

echo "[+] Lock key config files with immutable bit..."
chattr +i /etc/ssh/sshd_config
chattr +i /etc/fstab
chattr +i /etc/passwd
chattr +i /etc/shadow
chattr +i /etc/group

echo "[+] System hardening with Lynis..."
lynis audit system --quick

echo "[+] All done! Reboot recommended."