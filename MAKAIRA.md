# Makaira fork of Password Pusher

Upstream: <https://github.com/pglombardo/PasswordPusher>. This fork serves
`secrets.makaira.io` and `secrets.marmalade.group` from the Heroku app
`makaira-secrets` (team `makaira-payg-production`, EU, Heroku Postgres).

## What differs from upstream

Keep this list short; everything else should stay identical to upstream so syncs stay cheap.

| Change | Files |
|---|---|
| Slack slash command `/pwpush <secret>` at `POST /c` (removed upstream in #1626). If `PWP_SLACK_SIGNING_SECRET` is set, requests must be signed by Slack; otherwise any request is accepted (as before). | `app/controllers/slack_commands_controller.rb`, `config/routes.rb` |
| Per-host branding: `secrets.makaira.io` → Makaira, every other host → Marmalade. Toggle `PWP__BRAND__MAKAIRA_HOST_BRANDING=false`. | `app/helpers/makaira_branding_helper.rb`, `app/assets/images/makaira/`, one-line swaps in layouts/header/logo |
| Text push form: "Push it!" right under the payload; "(whichever comes first)", extra options and "save as default" hidden. | `app/views/pushes/_form.html.erb` |
| German wording (dative "Tagen/Aufrufen", etc.). | `config/locales/gettext/de/app.po` + compiled `.mo` |

Search for `Makaira fork` to find every touch point.

## Syncing with upstream

```sh
git fetch upstream
git merge upstream/master          # conflicts, if any, are in the files above
bin/rails test                     # needs Ruby from .ruby-version; Docker: ruby:<version>
cp config/settings.yml config/defaults/settings.yml   # upstream test requires both to match
# after editing de/app.po: msgfmt -o config/locales/gettext/de/LC_MESSAGES/app.mo config/locales/gettext/de/app.po
```

Run `bundle-audit check --update` before every deploy.

## Required Heroku config

| Variable | Value | Why |
|---|---|---|
| `PWPUSH_MASTER_KEY` | (existing) | Decrypts stored secrets. Never change it. |
| `PWP_SLACK_SIGNING_SECRET` | optional: Slack app → Basic Information → Signing Secret | If set, only requests signed by Slack are accepted on `/c`. Not required: the web form is open to anyone anyway. |
| `PWP__DISABLE_LOGINS` / `PWP__DISABLE_SIGNUPS` | `true` / `true` | There are no user accounts. Without these every page redirects to `/first_run`. |
| `PWP__PW__EXPIRE_AFTER_DAYS_DEFAULT` / `_MIN` / `_MAX` | `30` / `1` / `90` | Upstream ignores the old `EXPIRE_AFTER_*` vars (default would become 7 days). |
| `PWP__PW__EXPIRE_AFTER_VIEWS_DEFAULT` / `_MIN` / `_MAX` | `1` / `1` / `100` | Same (default would become 5 views). |
| `PWP__PW__ENABLE_RETRIEVAL_STEP` / `PWP__PW__RETRIEVAL_STEP_DEFAULT` | `true` / `true` | Explicit; matches the old setup. |
| `PWP__PW__ENABLE_DELETABLE_PUSHES` | `false` | Old setup had it off; upstream default is on. |
| `PWP__DEFAULT_LOCALE` | `de` | (existing) |

**Expiry cleanup must be scheduled.** A push only expires on its own when someone opens the link. Unopened
links past their limit keep their encrypted payload until a cleanup job runs. Upstream runs these jobs on a
`worker` dyno; we use Heroku Scheduler instead (add-on `scheduler`, hourly job):

```sh
bin/rails runner 'ExpirePushesJob.perform_now; CleanUpPushesJob.perform_now'
```

(The old fork shipped `rake daily_expiration` for the same purpose, but it was never scheduled. By
2026-12, 817 of 818 "active" secrets were past their expiry, some from 2022.)

## One-time upgrade from the 2022 fork (runbook)

**Done 2026-12-17** (releases v39/v40, backup b003, ~10 min maintenance). Kept for reference.

The old fork (Rails 6.1, `passwords` table) cannot jump straight to current upstream: the
`DropLegacyModels` migration refuses to run until upstream **v1.56.3** has copied `passwords` into
`pushes`. v1.56.3 does that copy in a background job, which needs to be run by hand since the app
has no worker dyno. Rehearsed 2026-12-17 on a temporary Heroku app with a copy of the production
database: 1038/1038 pushes copied, every non-empty secret decrypts (5 were already empty in the old
data), branding/German/defaults/form/Slack verified over HTTPS. Steps 1+2 took about 10 minutes.

Expected outage on both domains: about 15 minutes (two builds). Run from this repo with the Heroku CLI.

```sh
APP=makaira-secrets

# 0. Prepare (no outage)
#    - Heroku dashboard → Deploy: switch OFF automatic deploys from GitHub
heroku pg:backups:capture -a $APP
heroku config:set -a $APP \
  PWP__DISABLE_LOGINS=true PWP__DISABLE_SIGNUPS=true \
  PWP__PW__EXPIRE_AFTER_DAYS_DEFAULT=30 PWP__PW__EXPIRE_AFTER_DAYS_MIN=1 PWP__PW__EXPIRE_AFTER_DAYS_MAX=90 \
  PWP__PW__EXPIRE_AFTER_VIEWS_DEFAULT=1 PWP__PW__EXPIRE_AFTER_VIEWS_MIN=1 PWP__PW__EXPIRE_AFTER_VIEWS_MAX=100 \
  PWP__PW__ENABLE_RETRIEVAL_STEP=true PWP__PW__RETRIEVAL_STEP_DEFAULT=true \
  PWP__PW__ENABLE_DELETABLE_PUSHES=false
#    (the old app ignores all of these, so setting them early is safe)
heroku config -a $APP --json | python3 -c 'import sys,json;print(sum(k.startswith("PWP_") for k in json.load(sys.stdin)))'
#    must print 12 (13 if PWP_SLACK_SIGNING_SECRET is set). Check, don't assume: a typo here fails silently
#    Purge secrets that are past their limit (what the old app does when a link is opened):
heroku run -a $APP -- bundle exec rake daily_expiration

# 1. Step one: upstream v1.56.3 + data copy
heroku maintenance:on -a $APP
git fetch upstream tag v1.56.3 --no-tags
git push https://git.heroku.com/$APP.git v1.56.3^{commit}:refs/heads/main --force
#    release phase runs db:migrate (adds pushes table etc.)
heroku run -a $APP -- bin/rails runner \
  'MigrateDataToPushModelJob.perform_now
   SolidQueue::Job.where(class_name: "MigrateDataToPushModelJob").destroy_all
   puts "done=#{DataMigrationStatus.find_by(name: "push_model_migration")&.completed?} passwords=#{Password.count} pushes=#{Push.count}"'
#    must print done=true and pushes == passwords. If not: STOP, see rollback.

# 2. Step two: this fork
git push https://git.heroku.com/$APP.git makaira-upstream-rebase:refs/heads/main --force
#    release phase runs db:prepare → drops the legacy passwords table (irreversible without backup)

# 3. Clean up old config and reopen
heroku config:unset -a $APP EXPIRE_AFTER_DAYS_DEFAULT EXPIRE_AFTER_DAYS_MAX EXPIRE_AFTER_DAYS_MIN \
  EXPIRE_AFTER_VIEWS_DEFAULT EXPIRE_AFTER_VIEWS_MAX EXPIRE_AFTER_VIEWS_MIN \
  RETRIEVAL_STEP_DEFAULT RETRIEVAL_STEP_ENABLED DELETABLE_PASSWORDS_DEFAULT DELETABLE_PASSWORDS_ENABLED NODE_OPTIONS
heroku maintenance:off -a $APP

# 4. Schedule cleanup (see "Expiry cleanup" above)
heroku addons:create scheduler:standard -a $APP
heroku addons:open scheduler -a $APP   # add hourly job:
#   bin/rails runner 'ExpirePushesJob.perform_now; CleanUpPushesJob.perform_now'

# 5. Smoke test
#    - https://secrets.makaira.io and https://secrets.marmalade.group: right logo/title, German UI, defaults 30 days / 1 view
#    - open an existing secret link from before the upgrade
#    - create a secret via the form and via /pwpush in Slack, open both

# 6. Make master match production
git push origin makaira-upstream-rebase:master   # fast-forward; old master history is kept
#    then switch automatic deploys back on if wanted
```

### Rollback

- Release phase fails in step 1 or 2: Heroku keeps the previous release running; nothing to undo
  for code. Check `heroku releases -a $APP` and the release log.
- Anything wrong after step 2: the legacy tables are gone, so code rollback alone is not enough:
  ```sh
  heroku maintenance:on -a $APP
  heroku pg:backups:restore -a $APP --confirm $APP     # latest backup from step 0
  git push https://git.heroku.com/$APP.git master:refs/heads/main --force   # old code
  heroku maintenance:off -a $APP
  ```
  The old config vars are still set until step 3, so the old code runs as before.
