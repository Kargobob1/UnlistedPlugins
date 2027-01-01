# ExRemote

Watch and control your bot from your phone.

- **A web page** with what the bot is doing, start and stop, a live picture of the game you can tap on, and everything that happened.
- **Stats and logs**: what you earned, your maps, deaths and experience as graphs, and every find with its time.
- **Telegram and Discord** send you a warning when something needs you, from anywhere. Both also take orders.
- **Logs back in by itself** when the connection was lost while the bot was running, and starts the bot again.

It works with Pinguu-Pilot.

## Set it up

1. Switch ExRemote on in Unlisted and open its page.
2. Press **Create the program**, then **Copy the folder's path**. Paste the path into the address bar of Windows Explorer and double-click `ExRemote.cmd`.
3. A window with a QR code opens. If Windows asks about the firewall, allow private networks. Scan the code with your phone, which has to be in the same Wi-Fi.

That is all. Tick "Start ExRemote with Windows" in the window if you do not want to think about it again.

### Telegram (about two minutes)

On the page open **Settings**. Get a token from @BotFather, paste it, tap "Open your bot" and press Start.

### Discord

For warnings, paste a webhook address of your own server. To give orders as well, connect a bot of your own; the steps are in **Settings**.

### The page when you are not at home

Telegram and Discord work everywhere. For the page itself, install [Tailscale](https://tailscale.com) on the PC and the phone and sign in with the same account. The ExRemote window then offers a second address, starting with `http://100.`. It works from any PC or phone in your Tailscale network. To sign in on a device far from home, write `code` to your Telegram or Discord bot, or press "Connect another device" in the settings of a device that is already connected. Do not open a port in your router: the page is made for private networks and answers nobody else.

## Stats and Logs

**Stats** shows loot, experience, maps and deaths for one session, today or the whole week. Tap a figure to see its graph, and touch the graph to see a single moment. Below it are your maps and your best finds.

**Logs** lists finds, deaths, errors and maps as they happen. You can filter and search the list, and copy what you see as text, for example to ask for help.

- Recording starts when you install this version. Earlier sessions cannot be added.
- Maps you play by hand count too, not only the bot's.
- Values per hour are per hour in maps. Standing in the hideout or being logged out does not lower them.
- Values are market prices from Unlisted, in Exalted and Divine Orbs. Items without a market price, such as rares and unidentified uniques, add nothing to the total. Quest items are left out.
- The pages show the last 8 days. The history stays on your PC, in `%LOCALAPPDATA%\ExRemote\history`, and is deleted after 60 days.
- ExRemote.exe has to be running to save the history.

## When it warns you

- The bot has not moved for 3 minutes, or keeps failing at the same thing
- It has been in the same area for 25 minutes
- It died 3 times within 15 minutes
- It stopped by itself, or Pinguu-Pilot is gone
- You are logged out, and when logging back in did not work
- The loading screen hangs, the game froze, crashed or was closed

The numbers can be changed on the plugin's page.

## Orders in Telegram and Discord

`status`, `picture`, `run`, `stop`, `hideout`, `revive`, `login`, `logout`, `auto on`, `auto off`, `code`

## Good to know

- Logging back in uses the login the game has saved. ExRemote never sees, types or stores your password. If the game asks for it, or wants an update, you get a warning.
- Starting and stopping presses Pinguu's start key, F6 by default. If you changed it there, set the same key on the plugin's page.
- Keys and clicks need the game window in front, so ExRemote brings it there. When it logs in by itself it waits until nobody has used the PC for a minute; the page says what it is waiting for.
- The PC must not go to sleep or be locked. While the bot runs, ExRemote keeps it awake.
- If you run the game as administrator, run ExRemote as administrator too.
- If the PC itself or its internet is gone, nothing can warn you.

## Is it safe?

- The program is plain source code that comes with the plugin. Windows' own compiler turns it into a program on your PC; nothing is downloaded.
- Each phone needs a code from the window on your PC. A code works once and for ten minutes.
- Your Telegram and Discord tokens are stored encrypted for your Windows user, and only in your own profile. Orders are taken from you alone.
- In your home network the page is not encrypted. Through Tailscale it is.

To remove it: untick "Start ExRemote with Windows", choose Quit at the icon next to the clock, and delete the folder `%LOCALAPPDATA%\ExRemote`. This also deletes the history.

The headings use the font Archivo, copyright 2020 The Archivo Project Authors, under the SIL Open Font License 1.1. Its text is in [font-licence.txt](font-licence.txt).
