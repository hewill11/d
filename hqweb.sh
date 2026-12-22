#!/bin/bash
set -euo pipefail

# HQ-SRV — Apache, PHP 8.4 и MariaDB для сайта сотрудников
# Задание 7 • Debian 13 • Демо 2027, Build 4, с. 49–52

if [ "$EUID" -ne 0 ]; then
  echo "Запусти от root в /root" >&2
  exit 1
fi
cd /root
export DEBIAN_FRONTEND=noninteractive

CHECK='ls -la /root/Additional/web'
trap 'echo "Ошибка в $0, строка $LINENO. Проверьте командой $CHECK" >&2' ERR

SRC=/root/Additional/web
WEB=/var/www/html
for file in dump.sql index.php logo.png; do
  if [ ! -s "$SRC/$file" ]; then
    echo "Нет файла или он пуст — $SRC/$file. Проверьте $CHECK" >&2
    exit 1
  fi
done

CHECK='dpkg --audit'
echo "Обновляю список пакетов..."
apt update
echo "Устанавливаю apache2 mariadb-server mariadb-client php8.4 php8.4-mysqli libapache2-mod-php8.4..."
apt install -y apache2 mariadb-server mariadb-client php8.4 php8.4-mysqli libapache2-mod-php8.4

CHECK='journalctl -u mariadb -n 30 --no-pager'
systemctl enable --now mariadb
systemctl is-active mariadb

# Правим только четыре присваивания из примера на с. 51, исходники сохраняем.
CHECK='php -l /root/Additional/web/index.php'
TMP=$(mktemp -d /tmp/hqweb.XXXXXXXX)
trap 'rm -f "$TMP/index.php" "$TMP/dump.sql" "$TMP/page.html" "$TMP/logo.png"; rmdir "$TMP"' EXIT
cp "$SRC/dump.sql" "$TMP/dump.sql"
sed -E -f - "$SRC/index.php" > "$TMP/index.php" <<'SED'
  s/^[[:space:]]*\$servername[[:space:]]*=[^;]*;/\$servername = "localhost";/
  s/^[[:space:]]*\$username[[:space:]]*=[^;]*;/\$username = "web";/
  s/^[[:space:]]*\$password[[:space:]]*=[^;]*;/\$password = "P@ssw0rd";/
  s/^[[:space:]]*\$dbname[[:space:]]*=[^;]*;/\$dbname = "webdb";/
SED
for key in servername username password dbname; do
  if [ "$(grep -cF "\$$key = " "$TMP/index.php")" != 1 ]; then
    echo "Проверьте присваивание \$$key по с. 51 командой nano $SRC/index.php" >&2
    exit 1
  fi
done
php -l "$TMP/index.php"

CHECK='mysql -u root -e "SHOW TABLES IN webdb"'
mysql -u root <<'SQL'
CREATE DATABASE IF NOT EXISTS webdb;
CREATE USER IF NOT EXISTS 'web'@'localhost' IDENTIFIED BY 'P@ssw0rd';
GRANT ALL PRIVILEGES ON webdb.* TO 'web'@'localhost';
FLUSH PRIVILEGES;
SQL

# Не выполняем содержащий DDL дамп поверх таблиц с данными.
TABLES=$(mysql -u root -N -B webdb -e 'SHOW TABLES')
PENDING=/root/.webdb-import-pending
if [ -z "$TABLES" ]; then
  echo "Импортирую dump.sql в пустую webdb..."
  touch "$PENDING"
  mysql -u root webdb < "$TMP/dump.sql"
  TABLES=$(mysql -u root -N -B webdb -e 'SHOW TABLES')
  if [ -z "$TABLES" ]; then
    echo "Дамп не создал таблиц. Проверьте $CHECK" >&2
    exit 1
  fi
  rm -f "$PENDING"
elif [ -e "$PENDING" ]; then
  echo "Импорт прервался, в webdb есть таблицы. Проверьте $CHECK и сверяйте данные с $SRC/dump.sql" >&2
  echo "Только после проверки полноты импорта уберите метку командой rm $PENDING" >&2
  exit 1
else
  echo "В webdb уже есть таблицы. Сохраняю данные и проверяю сайт."
fi
CHECK='mysql -u web -p webdb -e "SHOW TABLES"'
MYSQL_PWD='P@ssw0rd' mysql -u web webdb -e 'SHOW TABLES'

CHECK='apache2ctl configtest && apache2ctl -M'
apache2ctl configtest
apache2ctl -M | grep -w php_module
mkdir -p "$WEB"
if [ -e "$WEB/index.html" ] && ! grep -qi 'Apache2 Debian Default Page' "$WEB/index.html"; then
  echo "Найден нестандартный index.html, удаление отменено. Проверьте head $WEB/index.html" >&2
  exit 1
fi
cp "$TMP/index.php" "$WEB/index.php"
cp "$SRC/logo.png" "$WEB/logo.png"
chown www-data:www-data "$WEB" "$WEB/index.php" "$WEB/logo.png"
chmod 755 "$WEB" "$WEB/index.php" "$WEB/logo.png"
rm -f "$WEB/index.html"

CHECK='journalctl -u apache2 -n 30 --no-pager'
echo "Перезапускаю Apache и проверяю сайт на порту 80..."
systemctl enable apache2
systemctl restart apache2
systemctl is-active apache2
CHECK='tail -n 30 /var/log/apache2/error.log'
wget -nv --timeout=5 --tries=1 -O "$TMP/page.html" http://192.168.100.2/
wget -nv --timeout=5 --tries=1 -O "$TMP/logo.png" http://192.168.100.2/logo.png
cmp "$TMP/logo.png" "$SRC/logo.png"
if ! grep -Fqi 'logo.png' "$TMP/page.html" || ! grep -Eqi '<table([ >]|$)' "$TMP/page.html" ||
   grep -Eq '<\?php|Fatal error|Uncaught mysqli' "$TMP/page.html"; then
  echo "В ответе нет готовой таблицы с логотипом или есть ошибка PHP. Проверьте $CHECK" >&2
  exit 1
fi
echo "OK — HQ-SRV, сайт на порту 80"

# До запуска распакуй Additional.iso в /root. На HQ-CLI открой http://192.168.100.2/
# Проверь логотип и сотрудников. На HQ-SRV — mysql -u root -e 'SHOW TABLES IN webdb'
# Изменены /var/www/html/index.php, logo.png, удалён стандартный index.html.
# Созданы webdb и web@localhost. Временная метка импорта — /root/.webdb-import-pending.
