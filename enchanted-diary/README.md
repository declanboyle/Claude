# Enchanted Diary

An iPad diary that reads what you write in it and writes back, by hand, on the same page.

You write with Apple Pencil. When you want an answer you tap **Ask the diary**. The iPad reads your handwriting,
a small server you run passes the words to Claude, and the reply is written beneath yours one pen stroke at a time.

See [TESTING.md](TESTING.md) for what has been tested, what has not, and known limitations.

## What you need

| For | You need |
| --- | --- |
| Building the app | A Mac with Xcode 16 or later |
| Running it on your iPad | An iPad on iPadOS 17 or later, and an Apple Account in Xcode (a free one works; see step 2) |
| Replies | An Anthropic API key, and somewhere to run the server: any computer on your network, or any host that runs Docker or Node 22 |

## 1. Start the server

The server holds the AI key so that the app never does. It stores nothing.

```sh
cd server
cp .env.example .env
openssl rand -hex 24          # paste the result into .env as DIARY_ACCESS_TOKEN
                              # and add your ANTHROPIC_API_KEY
npm ci && npm run build
node --env-file=.env dist/main.js
```

or with Docker:

```sh
docker build -t enchanted-diary server
docker run --env-file server/.env -p 8787:8787 enchanted-diary
```

**At home**, the iPad can use `http://<your computer's IP address>:8787` while both are on the same network.

**Anywhere else**, deploy the Docker image to a host that gives it an `https` address, and set the variables from
`.env.example` as secrets there. The app refuses unencrypted addresses outside your own network.

| Variable | Default | |
| --- | --- | --- |
| `ANTHROPIC_API_KEY` | required | Never leaves the server |
| `DIARY_ACCESS_TOKEN` | required | The secret the app presents; at least 24 characters |
| `DIARY_MODEL` | `claude-opus-5-6` | This model requires 30-day data retention on Anthropic's side; `claude-opus-5-5` does not |
| `DIARY_EFFORT` | `low` | `low` to `max`. Higher thinks longer before writing |
| `DIARY_REQUESTS_PER_MINUTE` | `40` | A ceiling on spending if the token leaks |
| `PORT` | `8787` | |

Each entry makes one request for the reply and, if memory is on, a second small one that looks for facts worth remembering.
Hard-to-read handwriting adds a third.

## 2. Put the app on your iPad

1. Open `EnchantedDiary.xcodeproj` in Xcode.
2. Select the **EnchantedDiary** target, then **Signing & Capabilities**. Choose your team and change the bundle
   identifier from `com.example.enchanteddiary` to something of your own.
3. Connect the iPad, choose it as the destination, and press Run. The first time, turn on Developer Mode on the iPad
   when it asks, and trust your certificate under Settings › General › VPN & Device Management.

With a free Apple Account the app must be reinstalled every seven days. A paid Apple Developer Program membership
lifts that, and is required for TestFlight or the App Store.

## 3. Connect them

On the last page of the introduction, or later in **Settings › Connection**, enter the server's address and your access
token. **Connect** checks the address, the token and the server's AI key, and says which one is wrong if one is.

## Using it

- Fingers write until a Pencil is used; after that they scroll and swipe between pages. Change this in Settings › Your pen.
- Double-tap or squeeze the Pencil to switch to the eraser and back.
- Tap the page while the diary is writing to have the rest appear at once.
- **More › What the diary read** shows the words behind each entry and lets you correct them.

## How it is made

```
EnchantedDiary/          The iPad app: SwiftUI around a UIKit page
  Diary/PageCanvas         PencilKit canvas, with the paper and the diary's ink aligned beneath it
  Diary/DiaryController    The conversation: saving, asking, following the pen across pages
  Diary/HandwritingReader  Apple Vision, on the iPad
  Model/                   SwiftData records, preferences, keychain
  Screens/                 Library, settings, introduction, export
DiaryCore/               Everything that needs no iPad: handwriting engine, recall, reading judgement, server client
server/                  Node and TypeScript, using the official Anthropic SDK
tools/                   Generators for the handwriting data and the Xcode project
```

**The diary's handwriting is strokes, not a font.** Each hand stores the path a pen takes through every letter. The
renderer writes each occurrence afresh, with its own size, slant, warp and pressure, on a baseline that wanders slightly,
with ink that pales until the nib is dipped again. Every point carries the moment the pen reaches it, so the animation is the
pen moving rather than text being uncovered. The same reply always produces the same ink, and more text never moves ink already
written, so the pen can start before the reply has finished arriving.

**Three things are kept apart**: your PencilKit strokes, the words read from them, and the diary's reply. Reading never
alters the strokes.

**Handwriting is read by Vision on the iPad.** Vision is good with print and unreliable with cursive, and can be confidently wrong,
so the ink is read twice, at two sizes, and the result checked against a dictionary and against the ink it leaves unread. When the readings are in doubt, an image of the entry goes to Claude to be read, if you
allow that, and otherwise the diary asks you. A wrong reading can still get past all of that, which is what **What the diary read** is for.

**Memory lives on the iPad.** For each entry, the app picks out earlier passages that share its subject or fall in the time it mentions
("last week", "three days ago") and sends those along with the facts you have approved. The model is told that this is all it remembers.

### Decisions that depart from the brief

- **Claude rather than OpenAI**, through Anthropic's official SDK. The provider is confined to `server/src/diary.ts`.
- **No iCloud sync.** It was optional, needs a paid developer account, and would put diary pages somewhere else by default.
- **Light paper only.** The interface does not follow Dark Mode, because PencilKit would invert the ink on the page.

## Tests

```sh
cd server && npm test                     # server
swift test --package-path DiaryCore       # handwriting, recall, client
```

The app's tests need the server running with its stand-in AI provider:

```sh
cd server && npx tsc -p tsconfig.test.json && node dist-test/test/e2e-server.js &
xcodebuild test -project EnchantedDiary.xcodeproj -scheme EnchantedDiary \
  -destination "platform=iOS Simulator,name=iPad Pro 11-inch (M4)"
```

GitHub Actions runs all of it on every push (`.github/workflows/enchanted-diary.yml`) and builds an unsigned release app.
