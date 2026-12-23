# AgentVM app
![AgentVM Icon](Icon/AgentVM-macOS-256@1x.png)

AgentVM.app is a Mac app for creating and managing [AgentVM](https://github.com/abra-code/agent-vm) images and boxes: the virtual machines, running macOS or Linux, that AI coding agents run in, isolated from your Mac. It is a companion to the `agent-vm` and `avm` command line tools: it guides you through setup and first use (the first images, a macOS restore file and an optional permission you grant by hand for a macOS image, a first box), then shows what exists and what runs, with the everyday actions one or two clicks away. Agents themselves run in Terminal (`avm`) or in [Cadabra](https://github.com/abra-code/Cadabra).

**[See how AgentVM works - an interactive presentation](https://abracode.com/Projects/AgentVM/)**

<a href="https://abracode.com/Projects/AgentVM/">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://abracode.com/Projects/AgentVM/images/poster-dark.png">
    <img src="https://abracode.com/Projects/AgentVM/images/poster-light.png" alt="AgentVM at a glance">
  </picture>
</a>

## Requirements

- macOS 27 or later, on a Mac with Apple silicon. The app does not open anywhere else.
- `agent-vm`, installed for your user account in `~/.local/bin`. The app offers to download and install it when it is missing or too old. Terminal, Cadabra and this app all run that one copy.

## Full Disk Access

[Apple has said](https://developer.apple.com/news/?id=p6zjojqw) that Full Disk Access largely sidesteps the privacy controls of macOS, that it was meant for apps such as backup tools, and that granting it will come to take a very explicit action by the user. It named AI agents as the reason.

AgentVM is the other way to run an AI agent.

- **On your Mac**, AgentVM neither needs nor asks for Full Disk Access. The agent runs in a box and sees only the project folder you share. That is the opposite of Apple's concern that an agent on the Mac has access to everything. Do not give an agent Full Disk Access on your Mac - put it in a VM box instead.

- **Inside a macOS image, Full Disk Access is optional.** The app's guide (Set Up... on an image) grants it to `agent-vm-guest`, the program that starts everything in a box. That grant covers the box's own disk, which holds nothing of yours. Without it boxes still work: only a program that opens the box account's Desktop, Documents or Downloads waits, on a question macOS asks on the box's screen. A Linux image has no such permission, and nothing in its boxes waits for one.

## Linux images and boxes

Since version 1.1 the app makes and runs Linux images and boxes beside macOS ones. A Linux box starts in seconds and is for work that does not need a Mac.

- **A first image without downloading macOS.** New Image... lists the Linux systems your agent-vm builds (Debian 13 and Ubuntu 26.04 today), each made from the distribution's own cloud image, which agent-vm downloads when it is needed. That needs no macOS restore file. How long it takes is mostly the downloads (the cloud image, and for Debian a kernel with 16 KiB memory pages): a few minutes on a fast connection.
- **Tools.** They are added as for a macOS image, by checking recipes: in the same build, or later in a copy of the image. The window lists the recipes that fit the system you start from.
- **Boxes.** A Linux box is made, started, stopped, recreated and deleted like a macOS box, with the same network rules and shared folder. Connect opens a shell in it and Run an Agent starts an agent in it.
- **A desktop, if you want one.** A Linux image has no screen unless it is built with a desktop recipe. There are three, and New Image... lets you check one:
  - `linux-xfce`, the XFCE desktop: about 94 MB to download and 430 MB in the image; a box with it uses about 0.9 GB of memory doing nothing, against 0.7 GB without a desktop. `linux-xfce-extras` adds XFCE's themes, icons, thumbnails and notifications.
  - `linux-gnome`, GNOME on Wayland: about 210 MB, 950 MB, and 1.1 to 1.4 GB of memory.
  - `linux-kde`, KDE Plasma on Wayland: about 340 MB, 1.35 GB, and 1.6 to 1.9 GB of memory.

  GNOME and KDE work on Debian and Ubuntu images, and have an option, `polkit`: `deny` (the default) refuses every program that asks for a privileged action, and `debian` follows the system's own rules (Debian's, or Ubuntu's in an Ubuntu image), which let the box user and every program in the box, an agent included, power the box off and mount disk images without a password. The image and every box made from it then have a screen: View shows a running box's desktop, already logged in, and View on the image opens it for changes made by hand. Give a box with a desktop 4 GB of memory or more. A box made before its image got the desktop gets it when it is recreated. The window of a running box has Send Clipboard and Get Clipboard, which copy text between your Mac and the box one way per click (the image's window has neither); a Linux box needs a clipboard tool, which the desktop recipes install since agent-vm 0.8.8 (an image built before gets it from Update, with Tools, and a box made before from Recreate). There is no 3D acceleration.
- **Sudo for a while.** A Linux box's user has no password and no sudo. The Allow sudo switch in a running box's pane asks first and then gives it sudo without a password, until the box stops or, with Keep After Restarts, until you turn the switch off. Use it to set a box up by hand, or to test an installer that runs `sudo` itself. Every program in the box, an agent included, can then become root, and turning it off does not undo what a program did meanwhile: the text after the switch then says the box had root, and only recreating the box makes it clean. A box whose image was built with the `linux-sudo` recipe has sudo from its image. It needs agent-vm 0.10.0.
- **Updates.** Update... on a Linux image installs the distribution's package updates, the tools' own updates and the newer guest daemon, the part of agent-vm that runs in the image.
- **The kernel's memory pages.** A Debian image is built with a kernel whose memory pages are 16 KiB, the Mac's own size; Ubuntu has no such kernel, and an Ubuntu image keeps its 4 KiB pages. The image and box panes say which each has.
- **Told apart at a glance.** The card of a Linux image or of a running Linux box is teal (a stopped box: slate), and every pane says which system an image or a box runs.
- **Beside two macOS boxes.** macOS runs at most two macOS virtual machines at once. Linux ones are not counted among them, and the app never holds a Linux box or build back for that limit.

What the app leaves to `agent-vm` in Terminal:

- an image from a cloud image file of your own (`image create --linux ... --cloud-image`), and building an image again from a fresh start (`image rebuild`);
- a program run as root in a Linux box, such as installing a system package (`agent-vm exec --user root`);
- copying files into a box (`box send`).

The rest is in `Docs/linux-boxes.md` of the [agent-vm](https://github.com/abra-code/agent-vm) repository: the systems, the account and root, the network, the shared folder.

## Sessions

Before an agent works on a project folder, avm (and Cadabra) can take a snapshot of it, a session, so that what the agent did can be undone. A snapshot costs nothing at first and more as the folder changes: build output that is rebuilt, and test files that are deleted, stay in every snapshot taken before, and deleting them from the folder frees nothing while a session holds them. Sessions kept for weeks can hold tens of gigabytes. Since version 1.2 the app shows what they hold, frees it, and can leave build output out of them:

- **The Sessions tab** lists projects, each with when its last session ended; the sort menu under the cards, beside the refresh arrow, orders them by size, the most to free first, or by date, the latest first. The plus button in the toolbar adds a project folder with no session yet, so that its exclusions can be chosen. Under the cards, the folder button opens the selected project's folder in Finder, and the trash button removes the project from the list: it discards the project's sessions and clears its exclusions, after asking, and leaves the folder itself alone (a project with an active session stays). A removed project comes back with its next session. A project whose sessions were discarded otherwise keeps its card while its folder is there. A project's pane lists its sessions with what each holds alone and with other sessions: sessions taken from one state of a project often hold nothing alone and a lot together, so the figure to go by is the one for the checked sessions, shown under the table. Opening the tab measures when the last measurement is more than six hours old or sessions were started since (seconds; more for a large store); the arrow at the right under the cards measures at once.
- **A session's changes:** Changes... under a project's session table, or a double-click on a session, opens a window of what the session changed in the project since it started, with what runs code later on this Mac flagged. Selecting a change compares it with the project as it was when the session started: a text file line by line, anything else in Quick Look previews side by side, a link or a folder in words. Undo Checked... restores the checked items, whole files and folders, not single lines; the agent's versions are moved to the session's folder, not deleted (Show Agent's Versions), and the rest of the session stays undoable. When a program started for the session is still running, the question says so first: stop the agent before undoing if you can. An undone session's changes are shown only, and what a snapshot left out cannot be undone.
- **Discarding** (Discard Checked... and Discard All Ended... in a project's pane) asks first, saying what it frees and that undo is then no longer possible; the sessions' records and reports stay. The discard button in the toolbar opens a window that discards the ended sessions of every project: those that ended before a day, or all of them, saying how many and what that frees. An active session is never discarded. Afterwards the app says what the disk gained.
- **The figures count what is freed once macOS has removed its local Time Machine snapshots,** which keep deleted data for up to a day (sooner when space runs short): a discard can seem to free little until then, and the app says so.
- **Settings** shows what sessions hold, and sets how long agent-vm keeps an ended session before it discards it on its own (14, 30 or 60 days, or Never, the default). This Mac's free disk space says what sessions hold that can be freed, and the macOS restore images agent-vm downloaded (about 27 GB each) can be removed there once the images are built.
- **A banner** at the bottom of the window says so when sessions hold 10 GB or more that can be freed.
- **Exclusions:** a project's sessions can leave its build output out of their snapshots, which is most of what old snapshots hold. Choose... on the Exclusions row of a project's pane looks through the project and lists the folders that look like build output, those git ignores of 1 GB or more and any folder of 5 GB or more near the top, with their sizes and why. What agent-vm finds plainly rebuildable is checked at first. Add Folder... adds any other folder of the project, chosen in a folder panel that opens in the project; a folder outside it is refused. Save keeps the checked list, and the next session of the project leaves those folders out (sessions already taken are not changed). What a snapshot left out is not protected: undo cannot restore it, and what an agent changes there is listed in the session's report but cannot be undone. Leave out only what can be made again, and the window warns when a checked folder may hold work that exists nowhere else.

## Logs

agent-vm records what it started in a box, what the box contacted and what was refused, in files on your Mac that nothing in a box can change. A box's Network and Programs windows show the recent connections and programs; for everything else the app shows where the files are.

- **A box and an image** each have a Logs row: the box's log files in Finder, and for an image the log of the job that last built or updated it (a Linux image also has the console of its system).
- **A build, an update or a start** has Show Log in Finder in its progress window: every step and line of the job, which agent-vm keeps for a week.
- **A deleted box** leaves its logs behind, for 30 days unless you change it. Settings says how many are kept and what they take, shows them in Finder, removes them, and sets for how long they are kept.
- **Where the Logs Are...,** in How to Use a Box, says which file answers which question, and gives the Terminal commands that read them.

## Time Machine

The Time Machine group in Settings has a checkbox for each of the store's Boxes, Images and Cache: a checked folder is left out of backups. A running box's disk changes all the time, and Time Machine would copy it whole at every backup; images and downloaded systems are large and can be made again. Sessions and logs are always backed up. Time Machine's own settings do not list these folders: the setting is on each folder, and AgentVM sets it again on a checked folder that agent-vm made again.

## How it works

AgentVM.app is an [OMC](https://github.com/abra-code/OMC) applet: its windows are [ActionUI](https://github.com/abra-code/ActionUI) JSON, and its actions are shell scripts that run `agent-vm` and read its `--json` output. It keeps no copy of what agent-vm knows, so whatever you do in Terminal or in Cadabra shows up here.

## Links

Other apps and scripts can open AgentVM.app at a place:

```sh
open agentvm://status          # the main window
open agentvm://box/<name>      # with that box selected
open agentvm://image/<name>    # with that image selected
open agentvm://logs            # the Where the Logs Are window
open agentvm://sessions        # the Sessions tab
```

A link only shows; it never changes a box or an image.

## Building

The repository holds the applet's own files; the OMC engine inside the bundle is installed by AppletBuilder. With AppletBuilder in `/Applications` or in `../OMC/Distribution`:

```sh
./update-agentvmapp.sh              # install the engine, thin to arm64, run the tests, sign (ad hoc)
./update-agentvmapp.sh --skip-tests # the same without the tests
```

The tests run with AppletBuilder's `appletbuilder test`; `Tests/README.md` says how.

## License

Apache License 2.0, as agent-vm. See `LICENSE`.
