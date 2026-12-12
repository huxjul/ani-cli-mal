# ani-cli MAL plugin

Keeps your [MyAnimeList](https://myanimelist.net) list in sync while you watch with [ani-cli](https://github.com/pystardust/ani-cli).

- An episode counts as **watched once you've seen more than 75%** of it.
- Your MAL entry is set to **Watching** with that episode count.
- After the **last episode of a season**, the entry is set to **Completed** and ani-cli asks you for a **rating (1–10)**, which you can skip.
- Progress is never lowered, so rewatching an old episode won't undo anything on MAL.
- Search results show your MAL status after the title, e.g. `Bakemonogatari (Watching)`.
- The episode list marks what you've watched on MAL and what comes next, e.g. `8 (Watched)`, `9 (Next)`.

## Requirements

- ani-cli (tested with 5.1 and 5.2) and its usual dependencies (`curl`, `fzf`)
- **mpv** as the player (VLC, IINA and flatpak mpv aren't supported)
- A MyAnimeList account
- On Windows: Git Bash

## Setup

### 1. Create a MAL API client

1. Log in to MAL and open <https://myanimelist.net/apiconfig>.
2. Click **Create ID** and fill in the form:
   - **App Type:** `web` (you need a Client Secret)
   - **App Redirect URL:** `http://localhost/`
   - Fill in the remaining required fields however you like.
3. Save, then copy the **Client ID** and **Client Secret**.

### 2. Create the `.env` file

Create a file named `.env` next to the plugin files:

```ini
ClientID=your_client_id
ClientSecret=your_client_secret
AppRedirectURL=http://localhost/
```

If you registered several redirect URLs, list them separated by `;`. The plugin uses the first one.

Keep this file private and don't commit it anywhere.

### 3. Install the plugin

Put these files in one folder:

```
ani-cli-mal.sh           the plugin
ani-cli-mal.lua          the mpv script that measures how far you watched
ani-cli-mal-install.sh   the installer
.env                     your MAL credentials
```

Then run the installer in a terminal (Git Bash on Windows):

```sh
# Scoop install on Windows (the default path)
sh ani-cli-mal-install.sh

# any other install: give the path to the ani-cli script
sh ani-cli-mal-install.sh /usr/local/bin/ani-cli
```

The installer copies the plugin files next to `ani-cli` and adds a few hook lines to it. Running it again is harmless.

### 4. Log in once

Watch any episode past 75% as usual. The next time ani-cli syncs, it prints a MAL login URL:

1. Open the URL in your browser and click **Allow**.
2. The browser is sent to `http://localhost/?code=...` and shows an error page. That's expected.
3. Copy the **whole URL** from the address bar and paste it into the terminal.

Your login is saved in `~/.local/state/ani-cli/mal-token` and renews itself automatically.

## Usage

Use ani-cli exactly as before. The plugin syncs at these moments:

- when you pick an entry in ani-cli's `next / replay / previous / … / quit` menu
- when the next episode starts
- right after mpv closes, if you use `--no-detach`

The confirmation message (`MAL: <title> -> episode 3/12 (watching)`) appears only briefly, because ani-cli clears the screen right after.

Once you're logged in, the menus also show your MAL list:

```
Select anime:                        Select episode:
1 Bakemonogatari (Watching)          7 (Watched)
2 Nisemonogatari (Plan to Watch)     8 (Watched)
3 Owarimonogatari                    9 (Next)
                                     10
```

The labels are only shown in the menu. ani-cli still gets the plain title and episode number, and range selection works as before.

Possible labels are `Watching`, `Completed`, `On Hold`, `Dropped` and `Plan to Watch`. Shows that aren't on your list get no label. The episode labels come straight from MAL, so they also reflect progress you set on the website.

## After updating ani-cli

An ani-cli update replaces the `ani-cli` script and removes the hooks. Your login and the plugin files stay. Run the installer again:

```sh
sh ani-cli-mal-install.sh
```

If it prints `patch failed`, the new ani-cli version changed too much. Your `ani-cli` is left untouched; see [HOW-IT-WORKS.md](HOW-IT-WORKS.md) to add the hooks by hand.

## Troubleshooting

| Problem | What to do |
|---|---|
| The MAL website doesn't show the new episode | MAL caches list pages. Reload with **Ctrl+F5**. |
| Nothing changes for a show you already finished | That's intended: progress is never lowered. |
| You can't find a show in your list | MAL may list it under another title, for example the Korean or Japanese name. |
| Login is broken or you want to switch accounts | Delete `~/.local/state/ani-cli/mal-token`. You'll be asked to log in at the next sync. |
| `MAL auth failed: invalid_client` | The Client ID or Client Secret in `.env` is wrong. |
| An episode wasn't counted | You watched 75% or less. Also, if you quit ani-cli while mpv is still open, the episode syncs the next time ani-cli runs. |
| Episodes like 12.5 aren't tracked | MAL only counts whole episodes, so these are skipped. |


## Known limits

- **Only mpv is supported.**
- **The 75% counts how far you got, not how long you watched.** Skipping ahead past 75% also counts.
- **Episode numbers above the MAL total are capped.** If the streaming site numbers a later season continuously (13–24) but MAL lists 12 episodes, the episode is treated as episode 12, which completes the season.
- **Search labels only cover the first 1000 entries of your MAL list.**
- **The menus wait for MAL.** Each search and each episode list adds one request to MAL, usually well under a second.
- **No spaces in the state folder path.** The ani-cli state folder (`ANI_CLI_HIST_DIR`) must not contain spaces.
