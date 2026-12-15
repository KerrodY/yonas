# Yonas

Yonas is a Discord-integrated Ruby on Rails application for managing [New World](https://www.newworld.com) game communities. It automates server setup, player build registration, PvP group creation, company applications, influence push tracking, and game update notifications — all through Discord slash commands.

## Tech Stack

| Technology | Purpose |
|---|---|
| Ruby 4.0.10 | Language |
| Rails 8.1 | Web framework |
| SQLite3 | Database |
| [Discordrb](https://github.com/shardlab/discordrb) | Discord bot framework |
| [Nokogiri](https://nokogiri.org/) | Web scraping (server status, news articles) |
| [Rufus-scheduler](https://github.com/jmettraux/rufus-scheduler) | Recurring scheduled tasks |
| Puma | Web server |
| RSpec | Testing |
| Docker | Containerised deployment |

## Project Structure

```
app/
├── commands/        # Discord slash command modules
│   ├── commands.rb        # General & server management commands
│   ├── forms.rb           # Company application commands
│   ├── influence_push.rb  # Influence push tracking commands
│   ├── player_builds.rb   # PvP build registration commands
│   └── pvp_groups.rb      # PvP group creation commands
├── models/          # ActiveRecord models
├── services/        # Bot singleton, server setup, boot logic
│   ├── discord_bot.rb     # Bot singleton with event listeners
│   ├── setup.rb           # Auto-creates roles, channels, reaction roles
│   └── start_bot.rb       # Initialises and authenticates the bot
├── tasks/           # Scheduled background tasks
│   ├── new_world_notifications.rb  # Server status & news monitoring
│   └── player_builds_task.rb       # Non-member build cleanup
config/
├── initializers/
│   └── bot.rb       # Entrypoint — starts tasks and bot on Rails boot
lib/
├── authenticate_user.rb  # Role-based command access control
└── data.rb               # Constants (roles, channels, weapons, etc.)
```

## CI/CD

Pushing to `master` is the whole deploy: a [Buildkite](https://buildkite.com) agent on the Raspberry Pi tests, builds and swaps in the new image. See [Deploying to a Raspberry Pi](#deploying-to-a-raspberry-pi). Brakeman and the importmap audit run in GitHub Actions (`.github/workflows/ci.yml`) on every pull request.

## Setup

### Requirements

- Ruby 4.0.10
- Bundler
- Docker (optional)

### Installation

1. Install dependencies:
   ```sh
   bundle install
   ```
2. Set up the database:
   ```sh
   rails db:create db:migrate db:seed
   ```

### Configuration

- Database settings: `config/database.yml`
- Discord bot token and secrets: `config/credentials/<environment>.yml.enc`

### Running

```sh
rails server
```

On boot, `config/initializers/bot.rb` starts the scheduled tasks and Discord bot automatically (skipped in test environment and Rails console).

### Testing

```sh
bundle exec rspec
```

## Roles & Permissions

Yonas automatically creates and manages Discord roles on each server. These control both Discord server permissions and bot command access.

### Company Roles

Permissions are cumulative — each role inherits all permissions from the roles below it.

| Role | Colour | Discord Permissions | Purpose |
|---|---|---|---|
| **Governor** | 🟣 Purple | Administrator | Full server control |
| **Consul** | 🔴 Red | + priority speaker, kick/ban members, manage channels & roles | Senior leadership |
| **Officer** | 🟠 Orange | + move/mute/deafen members, manage nicknames & messages | Moderation |
| **Member** | 🔵 Blue | + invite, reactions, stream, embeds, attachments, message history | Verified company members |
| **Guest** | ⚪ Grey | Read/send messages, connect, speak, slash commands, threads | New joiners (auto-assigned) |

### Command Access Groups

Bot commands are gated by named access groups defined in `lib/authenticate_user.rb`. If no group is specified, a command defaults to **Member**.

| Access Group | Allowed Roles |
|---|---|
| **Any** | Governor, Consul, Officer, Member, Guest |
| **Guest** | Guest |
| **Member** | Governor, Consul, Officer, Member |
| **Staff** | Governor, Consul, Officer |
| **Admin** | Governor, Consul |
| **Governor** | Governor |

### Weapon Roles

16 weapon roles (e.g. Sword and Shield, Great Axe, Life Staff) are auto-created on the server. When a player registers their PvP build, their old weapon roles are removed and the new ones are assigned automatically. These can be used to mention all players using a specific weapon.

### Crafting Roles

7 crafting trade roles — Weaponsmithing, Armoring, Engineering, Jewelcrafting, Arcana, Cooking, and Furnishing — are created on the server and self-assignable via reaction roles in the `🎲┃roles` channel.

## Bot Commands

### General & Server Management

| Command | Description | Access |
|---|---|---|
| `/help` | List all available Yonas commands | Member |
| `/server_status` | Check a New World server's online status | Member |
| `/scorpio` | Start a Scorpio respawn countdown timer (89 min) | Member |
| `/scorpio_stop` | Cancel the active Scorpio timer | Member |
| `/list_members` | List all users with the Member role | Member |
| `/roll` | Roll a six-sided dice | Member |
| `/subscribe_to_updates` | Subscribe the current channel to news notifications | Staff |
| `/unsubscribe_to_updates` | Unsubscribe the current channel from news notifications | Staff |
| `/cleanse` | Kick all non-owner, non-bot users from the server | Governor |

### Company Applications

| Command | Description | Access |
|---|---|---|
| `/apply` | Open a modal form to apply to join the company | Guest |
| `/review_applications` | Review and approve/reject all pending applications | Staff |

Approved applications automatically assign the Member role, remove the Guest role, and set the user's nickname to their in-game name.

### Player Builds

| Command | Description | Access |
|---|---|---|
| `/register_pvp_build` | Register or update your PvP war build (role, weapons, heartrune, armour) | Any |
| `/delete_pvp_build` | Delete your registered PvP build | Any |
| `/search_pvp_builds` | Search builds by weapon, armour weight, heartrune, or player name | Member |
| `/show_pvp_builds` | Display all registered PvP builds in a formatted table | Member |
| `/unregistered_pvp_builds` | List members who haven't registered a build | Staff |
| `/export_pvp_builds` | Export all builds to a CSV file | Staff |

### Influence Push

| Command | Description | Access |
|---|---|---|
| `/register_influence_push` | Log attendance for all users in your voice channel for a territory | Staff |
| `/influence_push_player_totals` | Show attendance stats and percentages for all players | Staff |

### PvP Groups

| Command | Description | Access |
|---|---|---|
| `/create_pvp_groups` | Auto-create balanced groups from players in your voice channel | Member |

Groups are split by role (Healer, Tank, DPS, Ranged DPS, Mage) to ensure balanced composition.

## Automated Server Setup

When Yonas joins a server (or on bot boot for existing servers), `Setup` runs three steps automatically. Existing roles, channels, and messages are skipped — nothing is duplicated.

### 1. Role Creation

Creates all company roles (Governor → Guest), weapon roles (16 weapons), and crafting roles (7 trades) if they don't already exist on the server.

### 2. Channel Creation

Creates a **YONAS** category with the following channels:

| Channel | Type | Visibility |
|---|---|---|
| `🤖┃general` | Text | Member, Officer, Consul |
| `📢┃announcements` | Text | Read: Member+ · Write: Officer+ |
| `👋┃welcome` | Text | Everyone |
| `🎲┃roles` | Text | Read-only for Member+ |
| `🏅┃admin` | Text | Officer, Consul |
| `📝┃applications` | Text | Officer, Consul |
| `📧┃yonas-feedback` | Text | Member, Officer, Consul |
| `👄┃Join to Create` | Voice | Member, Officer, Consul |

### 3. Reaction Roles

Posts embed messages in the `🎲┃roles` channel with emoji reactions for all weapon types and crafting trades. Users react to self-assign the corresponding role, and react again to remove it.

## Event Listeners

| Event | Behaviour |
|---|---|
| **Server join** | Triggers the full automated setup (roles, channels, reaction roles) |
| **Member join** | Auto-assigns the Guest role and sends a welcome message in `👋┃welcome` prompting the user to `/apply` |
| **Voice state update** | Join to Create — when a user joins `👄┃Join to Create`, a temporary voice channel named after them is created and they are moved into it. The channel is deleted automatically when empty |
| **Feedback message** | Messages sent in `📧┃yonas-feedback` are saved to the database and acknowledged with a random emoji reaction |

## Scheduled Tasks

All tasks are started via `config/initializers/bot.rb` on Rails boot (skipped in test environment and Rails console).

| Task | Interval | Description |
|---|---|---|
| **Server status monitor** | 4 minutes | Scrapes the New World server status page. Notifies `📢┃announcements` when servers go offline or come back online |
| **News scraper** | 1 hour | Scrapes newworld.com/news for new articles. Posts new articles to all channels subscribed via `/subscribe_to_updates` |
| **Build cleanup** | 1 hour | Deletes PvP builds for users who no longer have the Member role on the server |

## Database Models

| Model | Description |
|---|---|
| `PlayerBuild` | PvP build registrations (player, role, weapons, heartrune, armour weight, guest flag) |
| `CompanyApplication` | Company join applications with approve/reject status workflow |
| `InfluencePushRegistration` | Territory influence push attendance records (per player, per territory, per day) |
| `Feedback` | User feedback messages captured from the feedback channel |
| `NewsArticle` | Tracks the last scraped article URL to prevent duplicate notifications |
| `UpdateNotification` | Channels subscribed to receive news article notifications |
| `PvpEvents` | Temporary records used during PvP group creation |

## Future Planned Features

- **War Events Registration & Grouping** — Players will be able to register for war events. Groups will be created for these events, with the option to use predefined groups for organisation.
- **PvP Groups Improvements** — The PvP group creation feature will be enhanced to support specifying the number of players per group, allowing for more flexible team sizes.

## Deploying to a Raspberry Pi

Buildkite runs an agent **on the Pi itself**, so the arm64 image is built
natively: no registry, no cross-compilation, and no credentials leaving the box.
Pushing to `master` is the whole deploy.

### What runs

`.buildkite/pipeline.yml` is five steps, each gating the next:

| step | script | what it is for |
| --- | --- | --- |
| host check | `.buildkite/host-check.sh` | agent can reach docker, master key present, storage volume actually exists |
| test | `.buildkite/test.sh` | rspec (blocking) and rubocop (advisory) against the `build` image stage |
| build image | `.buildkite/build.sh` | builds and tags `yonas:<commit>`, then checks assets compiled and no secrets were baked in |
| image scan | `.buildkite/scan.sh` | flags fixable high/critical vulnerabilities in the image (reports, does not block) |
| deploy | `.buildkite/deploy.sh` | `docker compose up`, waits for `/up` to answer, tags `latest`, rolls back on failure, prunes old images |

`compose.yaml` runs a single `web` container: Puma, which also starts the
Discord bot and its schedulers once it has booted
(`lib/puma/plugin/discord_bot.rb`). It publishes port 3001 on the Pi. Never run
two of them — two bots on one token answer every command twice.

`/up` only proves Puma is answering, so the deploy also reads the container log
for `Discord bot failed to start` and flags it in the build. Logs go to STDOUT:

    docker compose logs -f web

Images are tagged with the commit, so the last five deploys are still on the box
and a rollback is a tag away:

    IMAGE_TAG=<commit> RAILS_MASTER_KEY=<key> docker compose up -d

### The database survives a clean checkout

Buildkite runs `git clean -ffxdq` before every build. The SQLite database lives
in the `yonas-storage` named Docker volume (see `compose.yaml`), which Docker
manages independently of the checkout, so cleaning it never touches the data.
It is the only copy of every server's config and every registered build — worth
a periodic `sqlite3 … ".backup"` copied off the SD card.

### One-time setup on the Pi

    .buildkite/setup-pi.sh <buildkite-agent-token>

Idempotent, and safe on a Pi that already runs other pipelines: it never
overwrites an existing agent config or environment hook. It installs docker and
the agent, tags the agent `queue=default-queue`, adds it to the docker group,
and appends a yonas block to `/etc/buildkite-agent/hooks/environment`.

Then fill in the secret and restart:

    # /etc/buildkite-agent/hooks/environment
    export YONAS_RAILS_MASTER_KEY=""   # contents of config/credentials/production.key

    sudo systemctl restart buildkite-agent

It is `YONAS_RAILS_MASTER_KEY`, not `RAILS_MASTER_KEY`, because that hook is
shared with other apps on the Pi, one of which sets the generic name to *its*
key. Leaving it empty fails the build with a clear message rather than deploying
with the wrong key. A key at `/etc/yonas/master.key` (where it lived before) is
still honoured when the variable is absent.

The key decrypts `config/credentials/production.yml.enc`, which holds the
Discord bot token. That file ships in the image on purpose — it is useless
without the key, which is never committed and never baked in.

Finally, in the Buildkite UI, create a pipeline for this repo whose only step is
`buildkite-agent pipeline upload`.

### First deploy on a new Pi

`host-check.sh` refuses to deploy when the `yonas-storage` volume is missing,
since `db:prepare` would otherwise bring the bot up healthy and empty rather
than failing loudly. If this really is a fresh install with no data to
preserve, set `ALLOW_EMPTY_DB=1` in the environment for that run and the volume
is created.

### Moving from the old `docker run` deploy

The pipeline used to start a bare container named `yonas`. The first compose
deploy stops it, starts the compose-managed one on the same `yonas-storage`
volume, and removes the old container only once the new one is healthy; if the
new one fails, the old container is started again.

## Contributing

Pull requests are welcome. For major changes, open an issue first.

## License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.
