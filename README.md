# GPCUtils

An extremely niche utility library for converting plans from Planning Center Services to a master control Obsidian Onyx cuelist.

General order of operations:
1. rake load_show - Loads the show file into the database.
2. rake create_service[id] - Downloads the plan from Planning Center Services and creates a `service.json` file that can be manipulated.
3. rake import_service - Imports the `service.json` file into the database.
4. rake save_show - Creates a massive SQL export of the show file that can be imported into the Onyx database.

**Note:** This is a work in progress and will need modifications to work with your specific use case. Use this as a starting point and modify as needed. I may make this more generic in the future, but for now it is very specific to my needs.


## Page 6

`onyx-page6` builds the service flow on playback page 6 of the live show from a Planning Center plan, while Onyx runs. Run it with no arguments for the options.

```bash
secrets ./onyx-page6 plan 86380456 --song "Battle Belongs=Misc Green:fast"
```

`releases` points each slot's release at the slot before it, for after someone fills slots by hand.

`plan` writes nothing to the show. `apply`, `releases` and `restore` need `--yes` to write, and save or need a snapshot of the page. Nothing here fires a cue.

`desktop` puts `Fix Page 6 Releases` and `Undo Page 6 Fix` on the lighting PC's desktop, which do what `releases` does with nothing else installed or connected. Shortcuts to both go on the desktop and in the Start menu, with Ctrl+Alt+F for the fix and Ctrl+Alt+U for the undo. It then runs the fix there and answers N, so nothing is written. Install the gem and run it again to update them.

## Service watch

`service-watch` reads the lighting PC, both ProPresenters, Companion, Unity, the ATEM and the Wing during a service and sends an alert through `ax tell` when something departs from the plan. It only reads. Song speeds are the ones `onyx-page6 plan` or `apply` was last given with `--song`.

It starts itself. `pco/schedule_builds.rb` runs hourly as an ax job and adds one run per service from Planning Center, from rehearsal (or 90 minutes before) to an hour after the end, and moves it when the plan moves. `--only watches` leaves out the CG 2 builds.

```bash
./service-watch --dry-run
./service-watch --replay onyx-2026-12-27.log --replay propres-2026-12-27.log
```

`watch/atem.rb` and `watch/wing.rb` run on CG 2 with the Ruby that comes with macOS, so keep them working on 2.6. The ATEM one asks for the audio meters and sends nothing else. The Wing one polls, because the desk has one subscription and taking it would cut off whoever holds it. `--silence` and `--stream-input` tune the check for a silent stream.

`test/fixtures/atem-1me4k-v8.2.txt` is a capture of a real switcher from [sofie-atem-connection](https://github.com/Sofie-Automation/sofie-atem-connection), MIT, copyright its authors.

## Plan watch

`pco/plan_watch.rb` compares every service in the next 10 days with the copy it saved last time and sends one card per plan through `ax tell` with what changed. It only reads Planning Center. It runs hourly as an ax job and does nothing between 22:00 and 07:00.

Changes to the order, songs, keys and times push to the phone, and so does anyone on audio, lighting, ProPresenter or cameras. Everything else is on the card only. People are only watched on Production Team, Band and Vocals: other teams are left out, and one it doesn't know is named in the run's output. Songs `pco/song_watch.rb` is waiting on, or has announced, don't push again.

```bash
secrets ruby pco/plan_watch.rb --dry-run
```

Copies are in `~/.local/state/gpc/plan-watch.json`. To see what a change would say, edit a copy of that file and pass it with `--state` and `--dry-run`.

## Reading the live show

`onyx-live` prints what Onyx is doing now: live cuelists, a page, macros, changes as they happen. Run it with no arguments for the list.

Everything here talks to Onyx through the [onyx](https://github.com/AustinLMayes/Onyx) gem, 1.3 or later. The gem writes the PowerShell and reads the answers, and `page6/lighting_pc.rb` gets them to the lighting PC over SSH.
