#!/usr/bin/env bats

# Debugging
teardown() {
	echo
	# TODO: figure out how to deal with this (output from previous run commands showing up along with the error message)
	echo "Note: ignore the lines between \"...failed\" above and here"
	echo
	echo "Status: ${status}"
	echo "Output:"
	echo "================================================================"
	echo "${output}"
	echo "================================================================"
}

# Checks container health status (if available)
# Relies on healchecks introduced in docksal/cli v1.3.0+, uses `sleep` as a fallback
# @param $1 container id/name
_healthcheck ()
{
	local health_status
	health_status=$(docker inspect --format='{{json .State.Health.Status}}' "$1" 2>/dev/null)

	# Wait for 5s then exit with 0 if a container does not have a health status property
	# Necessary for backward compatibility with images that do not support health checks
	if [[ $? != 0 ]]; then
		echo "Waiting 10s for container to start..."
		sleep 10
		return 0
	fi

	# If it does, check the status
	echo ${health_status} | grep '"healthy"' >/dev/null 2>&1
}

# Waits for containers to become healthy
_healthcheck_wait ()
{
	# Wait for cli to become ready by watching its health status
	local container_name="${NAME}"
	local delay=5
	local timeout=30
	local elapsed=0

	until _healthcheck "$container_name"; do
		echo "Waiting for $container_name to become ready..."
		sleep ${delay};

		# Give the container 30s to become ready
		elapsed=$((elapsed + delay))
		if ((elapsed > timeout)); then
			echo "$container_name healthcheck failed"
			exit 1
		fi
	done

	return 0
}

# To work on a specific test:
# run `export SKIP=1` locally, then comment skip in the test you want to debug

@test "Essential binaries" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start-bare

	run _healthcheck_wait
	unset output

	### Tests ###

	# List of binaries to check
	binaries=$(./tests/essential-binaries.sh)

	# Check all binaries in a single shot
	run make exec -e CMD="type $(echo ${binaries} | xargs)"
	[ "$status" -eq 0 ]
	unset output

	### Cleanup ###
	make clean
}

@test "Bare service" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start-bare

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check PHP FPM and settings
	# "sed -E 's/[[:space:]]{2,}/ => /g'" - makes the HTML phpinfo output easier to parse. It will transforms
	# "memory_limit                256M                                         256M"
	# into "memory_limit => 256M => 256M", which is much easier to parse
	phpInfo=$(docker exec -u docker "$NAME" bash -c "/var/www/docroot/php-fpm.sh phpinfo.php | sed -E 's/[[:space:]]{2,}/ => /g'")

	output=$(echo "$phpInfo" | grep "memory_limit")
	echo "$output" | grep "256M => 256M"
	unset output

	output=$(echo "$phpInfo" | grep "sendmail_path")
	echo "$output" | grep '/usr/bin/msmtp -t --host=mail --port=1025 --from=docker@cli'
	unset output

	run docker exec -u docker "$NAME" /var/www/docroot/php-fpm.sh nonsense.php
	echo "$output" | grep "Status: 404 Not Found"
	unset output

	# Check PHP CLI and settings
	phpInfo=$(docker exec -u docker "$NAME" php -i)

	output=$(echo "$phpInfo" | grep "PHP Version")
	echo "$output" | grep "${VERSION}"
	unset output

	# Confirm WebP support enabled for GD
	output=$(echo "$phpInfo" | grep "WebP Support")
	echo "$output" | grep "enabled"
	unset output

	output=$(echo "$phpInfo" | grep "memory_limit")
	# grep expression cannot start with "-", so prepending the expression with "memory_limit" here.
	# Another option is to do "grep -- '-...'".
	echo "$output" | grep "memory_limit => -1 => -1"
	unset output

	output=$(echo "$phpInfo" | grep "sendmail_path")
	echo "$output" | grep '/usr/bin/msmtp -t --host=mail --port=1025 --from=docker@cli'
	unset output

	# Check PHP modules
	output=$(docker exec -u docker "$NAME" php -m | diff <(./tests/php-modules.sh) -)
	[[ ${output} == "" ]]
	unset output

	### Cleanup ###
	make clean
}

# Examples of using Makefile commands
# make start, make exec, make clean
@test "Configuration overrides" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start -e ENV='-e XDEBUG_ENABLED=1 -e XHPROF_ENABLED=1'

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check PHP FPM settings overrides
	run make exec -e CMD='/var/www/docroot/php-fpm.sh phpinfo.php'
	echo "$output" | grep "memory_limit" | grep "512M"
	unset output

	# Check xdebug was enabled
	run make exec -e CMD='php -m'
	echo "$output" | grep -E "^xdebug$"
	unset output

	# Check xdebug was enabled
	run make exec -e CMD='php -m'
	echo "$output" | grep -E "^xhprof$"
	unset output

	# Check PHP CLI overrides
	run make exec -e CMD='php -i'
	echo "$output" | grep "memory_limit => 128M => 128M"
	unset output

	### Cleanup ###
	make clean
}

@test "Check PHP tools and versions" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check Composer v1 version (legacy)
	run docker exec -u docker "$NAME" bash -lc 'set -x; composer1 --version | grep "${COMPOSER_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Composer v2 version (default)
	run docker exec -u docker "$NAME" bash -lc 'set -x; composer --version | grep "${COMPOSER2_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Drush 8 version (legacy)
	run docker exec -u docker "$NAME" bash -lc 'set -x; drush8 --version | grep "${DRUSH_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Drupal Console version
	run docker exec -u docker "$NAME" bash -lc 'set -x; drupal --version | grep "${DRUPAL_CONSOLE_LAUNCHER_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Wordpress CLI version
	run docker exec -u docker "$NAME" bash -lc 'set -x; wp --version | grep "${WPCLI_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Terminus version
	run docker exec -u docker "$NAME" bash -lc 'set -x; terminus --version | grep "${TERMINUS_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Platform CLI version
	run docker exec -u docker "$NAME" bash -lc 'set -x; platform --version | grep "${PLATFORMSH_CLI_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Check Acquia CLI version
	run docker exec -u docker "$NAME" bash -lc 'set -x; acli --version | grep "${ACQUIA_CLI_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	### Cleanup ###
	make clean
}

@test "Check misc tools and versions" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start

	run _healthcheck_wait
	unset output

	### Tests ###

	# nvm
	run docker exec -u docker "$NAME" bash -lc 'nvm --version | grep "^${NVM_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# nodejs
	run docker exec -u docker "$NAME" bash -lc 'node --version | grep "^v${NODE_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# yarn
	run docker exec -u docker "$NAME" bash -lc 'yarn --version | grep "^${YARN_VERSION}"'
	[ "$status" -eq 0 ]
	unset output

	# Stock Ruby version in Debian 13 is 3.3.x
	run docker exec -u docker "$NAME" bash -lc 'ruby --version | grep "^ruby 3.3"'
	[ "$status" -eq 0 ]
	unset output

	# Stock Python version in Debian 13 is 3.13.x
	run docker exec -u docker "$NAME" bash -lc 'python3 --version 2>&1 | grep "^Python 3.13"'
	[ "$status" -eq 0 ]
	unset output

	# Check msmtp
	run docker exec -u docker "$NAME" bash -lc 'which msmtp | grep "^/usr/bin/msmtp"'
	[ "$status" -eq 0 ]
	unset output

	### Cleanup ###
	make clean
}

@test "Check MySQL client" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start

	run _healthcheck_wait
	unset output

	docker rm -vf "${NAME}-db" >/dev/null 2>&1 || true
	docker run -d --name "${NAME}-db" -e MYSQL_ROOT_PASSWORD=root docksal/mysql:8.0
	NAME="${NAME}-db" run _healthcheck_wait
	unset output

	### Tests ###

	# MySQL uses a self-signed certificate. Credentials are passed the way drush does it (via --defaults-file)
	host=$(docker inspect --format='{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "${NAME}-db")
	docker exec -u docker "$NAME" bash -c "printf '[client]\nuser=root\npassword=root\n' > /tmp/my.cnf && chmod 600 /tmp/my.cnf"
	for client in mysql mariadb; do
		run docker exec -u docker "$NAME" ${client} --defaults-file=/tmp/my.cnf --host="${host}" -Ne 'SELECT 1'
		[[ "$output" == "1" ]]
		unset output
	done
	for client in mysqldump mariadb-dump; do
		run docker exec -u docker "$NAME" ${client} --defaults-file=/tmp/my.cnf --host="${host}" --no-data mysql user
		echo "$output" | grep "Dump completed"
		unset output
	done

	### Cleanup ###
	docker rm -vf "${NAME}-db"
	make clean
}

@test "Check config templates" {
	[[ $SKIP == 1 ]] && skip

	# Source and allexport (set -a) variables from docksal.env
	set -a; source $(pwd)/../tests/.docksal/docksal.env; set +a

	# Config variables were loaded
	[[ "${SECRET_SSH_PRIVATE_KEY}" != "" ]]

	### Setup ###
	make start -e ENV="-e SECRET_SSH_PRIVATE_KEY"

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check private SSH key
	run make exec -e CMD='echo ${SECRET_SSH_PRIVATE_KEY}'
	[[ "${output}" != "" ]]
	unset output
	# TODO: figure out how to properly use 'make exec' here (escape quotes)
	run docker exec -u docker "${NAME}" bash -lc 'echo "${SECRET_SSH_PRIVATE_KEY}" | base64 -d | diff ${HOME}/.ssh/id_rsa -'
	[ "$status" -eq 0 ]
	unset output

	### Cleanup ###
	make clean
}

# Disabled for now as this test keeps failing sporadically.
@test "Check custom startup script" {
	skip # Disabled

	[[ $SKIP == 1 ]] && skip

	make start

	run _healthcheck_wait
	unset output

	# docksal/cli container healthcheck completes right before a customer startup scripts is executed
	# Give the custom startup script a little time to complete, otherwise this test will be randomly failing.
	sleep 2

	run docker exec -u docker "${NAME}" cat /tmp/test-startup.txt
	[ "$status" -eq 0 ]
	[[ "${output}" =~ "I ran properly" ]]

	### Cleanup ###
	make clean
}

@test "Check Platform.sh integration" {
	[[ $SKIP == 1 ]] && skip

	# Disabled for the time being
	# TODO: Figure out why these tests fail, then re-enable
	skip

	# Confirm secret is not empty
	[[ "${SECRET_PLATFORMSH_CLI_TOKEN}" != "" ]]

	### Setup ###
	make start -e ENV='-e SECRET_PLATFORMSH_CLI_TOKEN'

	run _healthcheck_wait
	unset output

	### Tests ###

	# Confirm token was passed to the container
	run docker exec -u docker "${NAME}" bash -lc 'echo SECRET_PLATFORMSH_CLI_TOKEN: ${SECRET_PLATFORMSH_CLI_TOKEN}'
	[[ "${output}" == "SECRET_PLATFORMSH_CLI_TOKEN: ${SECRET_PLATFORMSH_CLI_TOKEN}" ]]
	unset output

	# Confirm the SECRET_ prefix was stripped
	run docker exec -u docker "${NAME}" bash -lc 'echo PLATFORMSH_CLI_TOKEN: ${SECRET_PLATFORMSH_CLI_TOKEN}'
	[[ "${output}" == "PLATFORMSH_CLI_TOKEN: ${SECRET_PLATFORMSH_CLI_TOKEN}" ]]
	unset output

	# Confirm authentication works
	run docker exec -u docker "${NAME}" bash -lc 'platform auth:info --no-interaction'
	[ "$status" -eq 0 ]
	[[ ! "${output}" =~ "Invalid API token" ]]
	[[ "${output}" =~ "developer@docksal.io" ]]
	unset output

	### Cleanup ###
	make clean
}

@test "Check Pantheon integration" {
	[[ $SKIP == 1 ]] && skip

	# Disabled for the time being
	# TODO: Figure out why these tests fail sporadically, then re-enable
	skip

	# Terminus v3 is not yet fully compatible with PHP 8.1
	# TODO: Re-enable tests for Terminus v3 on PHP 8.1 once stable.
	# See: https://github.com/pantheon-systems/terminus/issues/2256
	[[ "${VERSION}" == "8.1" ]] && skip

	# Confirm secret is not empty
	[[ "${SECRET_TERMINUS_TOKEN}" != "" ]]

	### Setup ###
	make start -e ENV='-e SECRET_TERMINUS_TOKEN'

	run _healthcheck_wait
	unset output

	### Tests ###

	# Confirm token was passed to the container
	run docker exec -u docker "${NAME}" bash -lc 'echo SECRET_TERMINUS_TOKEN: ${SECRET_TERMINUS_TOKEN}'
	[[ "${output}" == "SECRET_TERMINUS_TOKEN: ${SECRET_TERMINUS_TOKEN}" ]]
	unset output

	# Confirm the SECRET_ prefix was stripped
	run docker exec -u docker "${NAME}" bash -lc 'echo TERMINUS_TOKEN: ${TERMINUS_TOKEN}'
	[[ "${output}" == "TERMINUS_TOKEN: ${SECRET_TERMINUS_TOKEN}" ]]
	unset output

	# Confirm we are logged in with the expected user
	run docker exec -u docker "${NAME}" bash -lc 'terminus site:list'
	[ "$status" -eq 0 ]
	[[ ! "${output}" =~ "You are not logged in." ]]
	unset output

	# Confirm we are logged in with the expected user
	# terminus auth:whoami is finicky/buggy and needs another command to run to create a session first.
	# See https://github.com/docksal/service-cli/issues/258
	run docker exec -u docker "${NAME}" bash -lc 'terminus auth:whoami'
	[ "$status" -eq 0 ]
	[[ ! "${output}" =~ "You are not logged in." ]]
	[[ "${output}" =~ "developer@docksal.io" ]]
	unset output

	### Cleanup ###
	make clean
}

@test "Check cron" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start

	run _healthcheck_wait
	unset output

	### Tests ###

	# Wait for cron to run.
	# This test keeps failing randomly...
	# Worst case, the wait would need to be 120s (double the 60s minimal interval possible with cron).
	sleep 90
	# Confirm cron has run and file contents has changed
	run docker exec -u docker "$NAME" bash -lc 'tail -1 /tmp/date.txt'
	[[ "${output}" =~ "The current date is " ]]
	unset output

	### Cleanup ###
	make clean
}

@test "Git settings" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start -e ENV='-e GIT_USER_EMAIL=git@example.com -e GIT_USER_NAME="Docksal CLI"'

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check git settings were applied
	run docker exec -u docker "$NAME" bash -lc 'git config --get --global user.email'
	[[ "${output}" == "git@example.com" ]]
	unset output

	run docker exec -u docker "$NAME" bash -lc 'git config --get --global user.name'
	[[ "${output}" == "Docksal CLI" ]]
	unset output

	### Cleanup ###
	make clean
}

@test "PHPCS Coding standards check" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start

	run _healthcheck_wait
	unset output

	### Tests ###

	# Check PHPCS libraries loaded
	# Normalize the output from phpcs -i so it's easier to do matches
	run docker exec -u docker "$NAME" bash -lc "phpcs -i | sed 's/,//g'"
	# The trailing space below allows comparing all values the same way: " <value> " (needed for the last value to match).
	output="${output} "
	echo "$output" | grep " Drupal "
	echo "$output" | grep " DrupalPractice "
	echo "$output" | grep " WordPress " # Includes WordPress-Core, WordPress-Docs and WordPress-Extra
	echo "$output" | grep " PHPCompatibility "
	echo "$output" | grep " PHPCompatibilityWP "
	echo "$output" | grep " PHPCompatibilityParagonieRandomCompat "
	unset output

	### Cleanup ###
	make clean
}

@test "VS Code Server" {
	[[ $SKIP == 1 ]] && skip

	### Setup ###
	make start -e ENV='-e IDE_ENABLED=1'

	run _healthcheck_wait
	unset output

	### Tests ###

	# code-server starts listening a few seconds after the container is reported healthy
	for i in {1..30}; do
		run make logs
		[[ "$output" =~ "HTTP server listening on" ]] && break
		sleep 1
	done
	echo "$output" | grep 'HTTP server listening on http://0\.0\.0\.0:8080'
	unset output

	### Cleanup ###
	make clean
}
