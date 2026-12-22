# Testing

Everything below ran on GitHub Actions (`.github/workflows/enchanted-diary.yml`): iPad simulators, Xcode 16.4.
All of it passed together in [run 50972268887](https://github.com/declanboyle/Claude/actions/runs/50972268887) on 22 December 2026.
**Nothing here has run on a physical iPad, with a real Apple Pencil, or against the real Claude API.** Those are listed under
[Not tested](#not-tested).

In the app's tests, handwriting is made of real PencilKit strokes or drawn on the simulated glass with a finger, and Apple's
Vision really reads it. The app talks over HTTP to the real server. Only the AI provider behind the server is a stand-in, which
returns set replies and failures.

| Suite | Tests | Runs on |
| --- | --- | --- |
| Server (`server/test`) | 19 | Node 22 |
| DiaryCore: handwriting, reading judgement, recall, client | 37 | macOS |
| App integration (`EnchantedDiaryTests`) | 21 | iPad Pro 11-inch simulator |
| Interface (`EnchantedDiaryUITests`) | 3 | iPad Pro 11-inch; the whole journey also on iPad Pro 13-inch and iPad mini |
| Release build for a real iPad, unsigned | builds | Xcode |

## The eighteen checks

| | Check | Result | How |
| --- | --- | --- | --- |
| 1 | Opening and closing | Passed | Launched, killed and relaunched in the interface tests |
| 2 | New session | Passed | Interface and integration |
| 3 | Writing with Apple Pencil | **Not tested** | Needs a real Pencil. The same canvas was tested with a finger |
| 4 | Writing with a finger | Passed | Letters drawn on the simulated glass |
| 5 | Erasing | Passed | Strokes rubbed out in the interface test |
| 6 | Undo and redo | Passed | Interface |
| 7 | Recognition | Passed, with limits | Capitals and neat print read correctly. Cursive varies: see below |
| 8 | AI response | Passed with a stand-in | The real API has not been called |
| 9 | Handwritten rendering | Passed | Layout, wrapping and overlap checked in code; screenshots looked at |
| 10 | Pen animation | Passed | Runs to the end, and mid-animation screenshots looked at. Smoothness not judged on a device |
| 11 | Continuing a conversation | Passed | A second question beneath the first reply; the model is sent both |
| 12 | Retrieving a conversation | Passed | From the library and through search |
| 13 | Memory | Passed | Suggested, approved, recalled, and withheld when switched off |
| 14 | Recovery after a restart | Passed | Pages and replies come back identical; unsent writing stays unsent |
| 15 | Network failure | Passed | Unreachable server, cut mid-reply, busy, bad credentials, refusal, then retry |
| 16 | Portrait | Passed | |
| 17 | Landscape | Passed | Turned with a conversation open; screenshot looked at. Not written on in landscape |
| 18 | Different iPad sizes | Passed | See the table above |

## What testing found, and what was fixed

- The pen fell behind on a slow device, so replies seemed never to finish. It now keeps to real time.
- Long replies froze the app by laying everything out again as each word arrived.
- Vision could skip words, or invent a fluent sentence, and be trusted. The ink is now read twice and the readings compared.
- VoiceOver could not reach the diary's replies.
- The introduction never stopped redrawing itself.
- A touch on the corner of **Ask the diary** drew a dot on the page.
- In the main handwriting, an "i" after a "d" disappeared into it.
- There was no sign of life while handwriting was being read.

## How well handwriting is read

One sentence, in three joined hands at two sizes each. These are drawn by the app's own pen, so they are only a rough guide to yours.

| Hand | Words right | What the app did |
| --- | --- | --- |
| Chancery | 100%, 90% | Trusted both |
| Correspondent | 90%, 80% | Asked for confirmation |
| Copperplate | 0%, 40% | Asked for confirmation |

## Not tested

- A particular iPadOS version. The simulators ran the newest one on the test Mac, which was not recorded; iPadOS 17, the oldest supported, was not tried.
- A real iPad, and so battery, heat, frame rate and how the ink feels.
- Apple Pencil: pressure, tilt, palm rejection, double-tap, squeeze, and the switch from finger to Pencil.
- Replies, memory suggestions and handwriting reading by the real Claude, including tone and how long they take.
- Signing, installing, TestFlight and the App Store.
- The server on a public host over HTTPS. The Docker image builds.
- VoiceOver in use. Replies are exposed to it, but nobody has listened.
- Very long diaries. Nothing was tried beyond a few conversations.

## Known limitations

- Joined-up writing will often need confirming, or permission for Claude to read an image of the entry.
- A wrong reading can still slip through. **More › What the diary read** shows the words and lets you change them.
- The diary writes in the Latin alphabet only. Other scripts are romanised.
- Diaries stay on one iPad: there is no sync. Use **Settings › Export everything** to keep a copy.
- The interface is always light.
