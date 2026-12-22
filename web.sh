#!/bin/bash
set -Eeuo pipefail
exec 3>&2 </dev/null >/dev/null 2>&1
trap 'printf "%s, строка %s, код %s\n" "$0" "$LINENO" "$?" >&3' ERR

cd /root/Additional/web
test -s dump.sql
test -s index.php
test -s logo.png
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
apt-get update -qq
apt-get -y -o Dpkg::Options::=--force-confold install apache2 mariadb-server mariadb-client php8.4 php8.4-mysql

systemctl enable --now mariadb apache2
mysql -u root <<'SQL'
CREATE DATABASE IF NOT EXISTS webdb;
CREATE USER IF NOT EXISTS 'web'@'localhost' IDENTIFIED BY 'P@ssw0rd';
GRANT ALL PRIVILEGES ON webdb.* TO 'web'@'localhost';
FLUSH PRIVILEGES;
SQL
tables=$(mysql -u root -Ns -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='webdb'")
if [[ $tables == 0 ]]; then
    mysql -u root webdb < dump.sql
fi
sed -E -f - index.php > /var/www/html/index.php <<'SED'
s/^([[:space:]]*\$servername[[:space:]]*=[[:space:]]*)[^;]*;/\1"localhost";/
s/^([[:space:]]*\$username[[:space:]]*=[[:space:]]*)[^;]*;/\1"web";/
s/^([[:space:]]*\$password[[:space:]]*=[[:space:]]*)[^;]*;/\1"P@ssw0rd";/
s/^([[:space:]]*\$dbname[[:space:]]*=[[:space:]]*)[^;]*;/\1"webdb";/
SED
php -l /var/www/html/index.php
install -m 0644 logo.png /var/www/html/logo.png
chown -R www-data:www-data /var/www/html
chmod -R 755 /var/www/html
rm -f /var/www/html/index.html
systemctl restart apache2
