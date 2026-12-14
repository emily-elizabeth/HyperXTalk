#!/bin/sh
# Runs on the server (deploy.sh copies it there and calls it). It makes what
# is running match what is in this folder:
#
#   image/         the server image's ingredients
#   apps/NAME/     one folder per app: its stack, app.conf and libs/
#
# An app's folder is read-only to it. What it saves (in its home or
# documents folder) lives in a Docker volume, hxtweb_data-NAME, which
# survives deploying again and removing the app.
#
# Every app gets its own container; one Caddy container in front gives each
# its web address and HTTPS certificate. Safe to run again at any time.
#
#   hxtweb-up.sh [app-to-restart]
#   hxtweb-up.sh list            what is deployed: "APP name|address|state"
#   hxtweb-up.sh log NAME        the last lines an app has written
#   hxtweb-up.sh remove NAME     delete an app and stop serving it
#   hxtweb-up.sh stop NAME       stop an app; it stays stopped until started
#                                or deployed again
#   hxtweb-up.sh start NAME      start a stopped app
#   hxtweb-up.sh restart NAME    stop and start an app
#   hxtweb-up.sh stopped-page [NAME]
#                                set what a stopped app's address shows, from
#                                standard input: a heading on the first line,
#                                a message on the rest. With NAME, for that
#                                app; without, for every app that has none of
#                                its own. Nothing: back to the page it would
#                                otherwise show.
#
# That text is kept here, in stopped-page.txt and stopped-pages/NAME.txt. It
# is this server's: deploying does not change it.
#
# hxtweb-script 5   (the deploy window reads this line: it replaces a script
#                    with a lower number before asking it to stop, start or
#                    restart an app)
set -eu

cd "$(dirname "$0")"

app_domain() {
    sed -n 's/^ *domain *= *//p' "apps/$1/app.conf" 2> /dev/null | head -1 | tr -d ' \r'
}

# Only ever a plain app name that exists: nothing that could point outside
# apps/.
need_app() {
    case "${1:-}" in
        "" | *[!a-z0-9-]*) echo "Not an app name: ${1:-}" >&2; exit 1 ;;
    esac
    if [ ! -d "apps/$1" ]; then
        echo "There is no app called $1 here." >&2
        exit 1
    fi
}

did=""
case "${1:-}" in
    stop)
        need_app "${2:-}"
        # the mark keeps it stopped when other apps are deployed
        : > "apps/$2/.stopped"
        if [ -n "$(docker ps -q --filter "name=^hxtweb-app-$2-1$")" ]; then
            docker stop -t 5 "hxtweb-app-$2-1" > /dev/null
        fi
        echo "Stopped $2. Its address shows the stopped page until it is started."
        echo "HXTWEB-DID stop $2"
        exit 0
        ;;
    stopped-page)
        if [ -n "${2:-}" ]; then
            need_app "$2"
            mkdir -p stopped-pages
            page="stopped-pages/$2.txt"
        else
            page="stopped-page.txt"
        fi
        cat > stopped-page.new
        if [ -n "$(tr -d ' \t\r\n' < stopped-page.new)" ]; then
            mv stopped-page.new "$page"
            echo "Set the page ${2:-every app} shows when stopped."
        else
            rm -f stopped-page.new "$page"
            echo "Back to the usual page for ${2:-every app}."
        fi
        did="HXTWEB-DID stopped-page"
        set --
        ;;
    restart | start)
        need_app "${2:-}"
        rm -f "apps/$2/.stopped"
        # the app's engine ends and a new one starts: nothing it held in
        # memory is kept, and its uptime begins again
        if [ -n "$(docker ps -aq --filter "name=^hxtweb-app-$2-1$")" ]; then
            docker restart -t 5 "hxtweb-app-$2-1" > /dev/null
            echo "Running $2 afresh."
            echo "HXTWEB-DID $1 $2"
            exit 0
        fi
        # it has no container yet: set everything up as usual
        did="HXTWEB-DID $1 $2"
        set --
        ;;
    list)
        for dir in apps/*/; do
            [ -d "$dir" ] || continue
            name=$(basename "$dir")
            # what Docker says, not what was asked for
            state=$(docker ps --filter "name=^hxtweb-app-$name-1$" --format '{{.Status}}' 2> /dev/null | head -1)
            if [ -z "$state" ]; then
                state="Not running"
                [ -f "$dir.stopped" ] && state="Stopped"
            fi
            echo "APP $name|$(app_domain "$name")|$state"
        done
        exit 0
        ;;
    log)
        need_app "${2:-}"
        docker logs --tail 80 "hxtweb-app-${2:-}-1" 2>&1 || true
        exit 0
        ;;
    remove)
        need_app "${2:-}"
        rm -rf "apps/$2" "stopped-pages/$2.txt"
        echo "Removed $2. Anything it had saved is kept in the Docker volume hxtweb_data-$2."
        set --
        ;;
esac

if ! docker compose version > /dev/null 2>&1; then
    echo "Docker is not installed on this machine. Install it once with:" >&2
    echo "  curl -fsSL https://get.docker.com | sh" >&2
    exit 1
fi

echo "Building the server image (the first time takes a few minutes)..."
# The engine comes from the HyperXTalk release named in the Dockerfile. To
# serve with another (a build that is in no release yet), either put its
# AppImage beside this script as engine.AppImage, or give its address in
# ENGINE_URL.
if [ -f engine.AppImage ]; then
    cp engine.AppImage image/engine.AppImage
    ENGINE_URL=engine.AppImage
    echo "Using the engine in $(pwd)/engine.AppImage"
fi
docker build --quiet -t hxtweb-engine \
    ${UBUNTU_MIRROR:+--build-arg UBUNTU_MIRROR="$UBUNTU_MIRROR"} \
    ${ENGINE_URL:+--build-arg ENGINE_URL="$ENGINE_URL"} image > /dev/null

# Two apps cannot share a web address: the front end would refuse its whole
# configuration and no change would take effect. Say so before touching
# anything. (It usually means the same stack was deployed under two names.)
clash=$(for dir in apps/*/; do
    [ -d "$dir" ] || continue
    domain=$(sed -n 's/^ *domain *= *//p' "$dir/app.conf" 2> /dev/null | head -1 | tr -d ' \r')
    [ -n "$domain" ] && echo "$domain $(basename "$dir")"
done | sort | awk '{ if ($1 == last) print "  " $1 ": " lastname " and " $2; last = $1; lastname = $2 }')
if [ -n "$clash" ]; then
    echo "Two apps are set to the same web address:" >&2
    echo "$clash" >&2
    echo "Give one a different address, or remove the one you do not want:" >&2
    echo "  rm -r $(pwd)/apps/NAME   and then run   sh $(pwd)/hxtweb-up.sh" >&2
    exit 1
fi

# What a stopped app's address shows. Only ever text: nothing in it is
# taken as HTML, or as anything the front end would fill in.
as_text() {
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/{/\&#123;/g' -e 's/}/\&#125;/g'
}
# The app's own page, else the server's, else the usual one.
page_for() {
    page_heading="This web app is not running"
    page_message="It has been stopped, or is just starting up. Please try again in a little while."
    for page in "stopped-pages/$1.txt" stopped-page.txt; do
        if [ -s "$page" ]; then
            page_heading=$(head -1 "$page" | tr -d '\r' | as_text)
            page_message=$(tail -n +2 "$page" | tr -d '\r' | as_text | sed -e '$!s/$/<br>/' | tr -d '\n')
            return 0
        fi
    done
}

# One web address and one container per app.
: > Caddyfile
cat > docker-compose.yml <<EOF
# Written by hxtweb-up.sh; edits here are overwritten.
services:
  caddy:
    image: caddy:2
    restart: unless-stopped
    ports:
      - "${HXTWEB_HTTP_PORT:-80}:80"
      - "${HXTWEB_HTTPS_PORT:-443}:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
EOF

count=0
volumes=""
for dir in apps/*/; do
    [ -d "$dir" ] || continue
    name=$(basename "$dir")
    domain=$(sed -n 's/^ *domain *= *//p' "$dir/app.conf" 2> /dev/null | head -1 | tr -d ' \r')
    if [ -z "$domain" ]; then
        echo "Skipping $name: its app.conf has no 'domain = ...' line." >&2
        continue
    fi
    # A name with no dot, or under .localhost, cannot have a certificate.
    case "$domain" in
        *.localhost | localhost) address="http://$domain" ;;
        *.*) address="$domain" ;;
        *) address="http://$domain" ;;
    esac
    page_for "$name"
    cat >> Caddyfile <<EOF
$address {
    reverse_proxy app-$name:8765 {
        # updates are streamed to the browser; they must not be held back
        flush_interval -1
    }
    # the app is stopped, or still starting: say so instead of a blank page
    handle_errors 502 503 504 {
        header Content-Type "text/html; charset=utf-8"
        header Cache-Control "no-store"
        respond <<HTML
            <!doctype html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>Not running</title>
            <style>
            body { margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center; font: 16px/1.5 system-ui, sans-serif; background: #f4f4f5; color: #27272a; }
            main { max-width: 26em; padding: 2em; text-align: center; }
            h1 { font-size: 1.4em; margin: 0 0 0.5em; }
            p { margin: 0; color: #52525b; }
            @media (prefers-color-scheme: dark) { body { background: #18181b; color: #f4f4f5; } p { color: #a1a1aa; } }
            </style>
            </head>
            <body>
            <main>
            <h1>$page_heading</h1>
            <p>$page_message</p>
            </main>
            </body>
            </html>
            HTML 503
    }
}

EOF
    cat >> docker-compose.yml <<EOF
  app-$name:
    image: hxtweb-engine
    platform: linux/amd64
    restart: unless-stopped
    volumes:
      - ./apps/$name:/site:ro
      - data-$name:/home/hxtweb
EOF
    volumes="$volumes  data-$name:
"
    count=$((count + 1))
    echo "  $name -> $address"
done

cat >> docker-compose.yml <<EOF
volumes:
  caddy_data:
  caddy_config:
$volumes
EOF

if [ "$count" -eq 0 ]; then
    # the last app has gone: stop everything, front end included
    docker compose -p hxtweb down > /dev/null 2>&1 || true
    echo "No apps to serve; everything is stopped."
    [ -z "${did:-}" ] || echo "$did"
    exit 0
fi

# An app reads its stack when it starts, so one that is already running has
# to be restarted to pick up a new version. A new one just starts.
was_running=""
if [ -n "${1:-}" ]; then
    was_running=$(docker compose -p hxtweb ps -q --status running "app-$1" 2> /dev/null || true)
fi

if ! docker compose -p hxtweb up -d --remove-orphans --quiet-pull > up.log 2>&1; then
    cat up.log >&2
    exit 1
fi
rm -f up.log
# Caddy picks up new addresses without dropping the other apps.
docker compose -p hxtweb exec -T caddy caddy reload --config /etc/caddy/Caddyfile > /dev/null 2>&1 || true
if [ -n "$was_running" ]; then
    docker compose -p hxtweb restart "app-$1" > /dev/null 2>&1 || true
fi
# apps that were stopped on purpose stay stopped
for dir in apps/*/; do
    if [ -f "$dir.stopped" ]; then
        docker compose -p hxtweb stop "app-$(basename "$dir")" > /dev/null 2>&1 || true
    fi
done
echo "Serving $count app(s)."
[ -z "${did:-}" ] || echo "$did"
