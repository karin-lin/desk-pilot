# DeskPilot

A Mac desktop agent you can interrupt mid-sentence. You type or speak a task, it reads the app's interface, scrolls, clicks and types, then looks again to check the result.

The part it focuses on is **stopping and changing course**. While it scrolls through a list you can say "stop, go back a bit, click the second one". It stops at once, drops the old plan, and carries out the new one.

Written in Swift with no third-party dependencies.

English / [简体中文](README.zh-CN.md)

> **Beta.** The logic is covered by a large simulated test suite. Version 2.0.2 has not yet been tested with a real microphone, a real mouse or real apps. It controls your computer, so read [Before you run it](#before-you-run-it) first.
>
> The interface, spoken commands and code comments are in Chinese. Some English and Japanese phrases are understood too.

## Two ways to use it

- **Panel**: press `⇧⌥Space` to open it, press again to talk. Claude plans the steps through your own logged-in [Claude Code](https://docs.claude.com/en/docs/claude-code) command line. Short commands such as "back a bit" or "click the second one" are handled on your Mac without asking Claude.
- **MCP server**: lets Claude Code see and operate the apps you approve.

## What happens when you interrupt it

1. When it hears you start speaking, it stops sending new actions, before it knows what you said.
2. If you said "stop", the old task ends. If you said something else, the plan is revised.
3. "Go back a bit" and "click the second one" are matched against the rows that are visible now, not the ones from before.
4. If it can't tell what you meant, your words go into the input box and nothing is done.

If you touch the mouse while it is using the real pointer, it lets go. It only releases keys and buttons it pressed itself.

In simulation, a click lands about 0.16 seconds after your sentence has been recognised. That leaves out the time to detect the end of speech, transcribe it, and wait for a real app to respond.

## Where it works on your screen

- Ask for something you want to see ("open…", "show me…") and it brings that app to the front and leaves it there.
- Ask only for an answer ("how much is…", "look up…") and it works behind your windows. If it has to bring an app forward to type, it takes you back to the window you were in.
- In Chrome's address bar, the suggestion list is greyed out in screenshots and never read, because it shows your browsing history.

## Before you run it

- It needs **Accessibility** permission to read and click, and **Screen Recording** permission to take pictures of the window it works in. macOS grants these for all apps. The limits below are enforced only by DeskPilot's own code.
- Text and screenshots from the windows you approve are **sent to Claude**.
- Speech is transcribed on your Mac. The first use may download Apple's speech model.
- It asks before using each app, before each new website, and before buttons that send, delete, pay or submit.
- It refuses trading apps, banks and payment sites, password managers, terminals, System Settings and password fields. The list works by name and address, so it cannot catch everything.
- These checks guard against mistakes. They do not protect you from malicious software.
- To stop it, press **Stop**, or press `Esc` twice.

Optional modes can send your voice and the approved window to OpenAI or Google, or window images to Agnes. They stay off unless you provide that service's API key and confirm in the panel.

## Build

You need macOS 26, an Apple silicon Mac, and Xcode with Swift 6.

```bash
git clone https://github.com/karin-lin/desk-pilot.git
cd desk-pilot
bash build.sh          # writes build/DeskPilot.app and signs it; does not launch it
open -n build/DeskPilot.app
```

If you have an Apple Development certificate the script uses it. Otherwise the app gets an ad-hoc signature, and macOS will ask for permissions again after each rebuild.

There is no prebuilt download, because the app is not notarized.

## Connect it to Claude Code

Start with one app:

```bash
claude mcp add deskpilot -- "$PWD/build/DeskPilot.app/Contents/MacOS/DeskPilot" --mcp --only com.google.Chrome
```

`--only` takes a comma-separated list of bundle identifiers. Anything else is refused. Leave it out and Claude Code can request any app that is not on the block list, which is not recommended.

macOS assigns the permissions to the program that started it, such as your terminal or editor. The tools and error codes are described in [docs/mcp-interface.zh-CN.md](docs/mcp-interface.zh-CN.md) (Chinese).

## Try the interruption safely

`testapp/` builds a separate app with a made-up list. It runs the same task loop, but every action only changes that list. It cannot move your mouse, record the screen or reach the network, and the microphone stays off until you turn it on.

```bash
bash testapp/build.sh
open -n "testapp/build/DeskPilot 测试.app"
```

Click **开始往下滚** (start scrolling), then **当作说了** (pretend I said it).

## Tests

```bash
bash offline/freeze/run.sh          # a few minutes
bash offline/freeze/run.sh full     # interrupts at every step, about 13 minutes on an M4
python3 -I offline/freeze/mutate.py # breaks the code on purpose to see if the tests notice
bash offline/freeze/soak.sh         # long run: one panel, many tasks, random interruptions
python3 -I offline/mcp_soak.py build/DeskPilot.app/Contents/MacOS/DeskPilot  # MCP stress, sends only messages that do nothing
```

They run in a macOS sandbox with made-up windows, events and audio. They cannot reach the real mouse, screen, microphone or network.

What the tests cannot tell you:

- Nothing has been checked against a real microphone, or real apps, in 2.0.2. An earlier version (1.4) passed 47 of 48 real-mouse checks in a dedicated test window. The remaining one stopped without clicking.
- While continuous viewing is on, a change in the picture during a task is sent to Claude for a second look before the next step. This is on by default, adds roughly one to two seconds each time and uses more of your quota. Turn it off in the menu with 「看屏时边做边核对」. Without continuous viewing, with the check off, or in a browser, a change that shows only in the pixels and not in the interface text can be missed.

## Code map

| Path | What it does |
|---|---|
| `src/Panel.swift` | Panel, menu bar, shortcuts |
| `src/Agent.swift`, `Brain.swift` | Task loop, Claude session |
| `src/Voice.swift` | Speech, sentence detection, who has the floor |
| `src/Reflex.swift` | Short commands handled on the Mac |
| `src/Hand.swift`, `Input.swift` | Reading the interface, the only place that sends input |
| `src/Gate.swift`, `Safety.swift` | Approvals and rules |
| `src/MCP.swift`, `Controller.swift` | MCP server |
| `offline/`, `testapp/` | Tests and the test app |

## License

[MIT](LICENSE)
