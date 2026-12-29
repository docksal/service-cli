#!/usr/bin/env bash

# MariaDB client 11.4+ requires a verified TLS connection by default, which fails with MySQL and MariaDB < 11.4 servers.
# This cannot be set in /etc/mysql, because drush uses --defaults-file, which skips the global config.

# --defaults-* options are only accepted as the first arguments
first=()
while [[ "$1" == --*defaults* ]]; do first+=("$1"); shift; done

exec /usr/bin/"${0##*/}" "${first[@]}" --skip-ssl-verify-server-cert "$@"
