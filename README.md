# Telltale

A private health diary for iPhone and Android. Write one line about how you
feel. Telltale keeps count, shows patterns in your own notes and makes a
clear one-page report for your next appointment.

Living with a long-term illness often means explaining months of ups and
downs in a few minutes. Telltale is there to help you remember. The code is
open so that you can check what it does with your notes, and help make it
better.

**Telltale is a diary, not a medical device.** It doesn't diagnose, treat,
predict or give medical advice. In an emergency, call your local emergency
number.

## Private by design

- What you write stays on your phone, encrypted. There is no account, no
  server, no ads and no tracking.
- The optional writing help is a language model that runs on the phone
  itself. The app downloads the public model files; your notes aren't sent
  anywhere.
- Apple Health and Health Connect data is optional and read only.

## How it works

![How Telltale works: writing, sorting, the receipt, the encrypted diary, patterns and reports all happen on the phone. Only model files come in, the App Store handles the plan, and files go out only when you share them.](docs/how-it-works.svg)

1. You write one line, typed or spoken. Built-in rules, not AI, sort it:
   the complaint, how bad it is, the body part and any medicines.
2. A receipt shows what was saved, with at most two questions. If you named
   a body part, the body map opens to ask where.
3. The entry is saved in an encrypted database on the phone. Home, History,
   the pattern finder and the report all read from there.
4. Only three things cross the edge of the phone: the public model files (if
   you turn on writing help), the App Store plan, and files you choose to share.

## What it does

- Sorts one line, typed or spoken, under the right complaint, in English or
  Dutch, and shows you what it saved so you can correct it
- Lets you mark where it hurts on a 3D body
- Counts days, severity, readings and medicines, as you wrote them
- Shows possible links in your notes, with the numbers behind them, and never
  as a cause
- Keeps track of a challenge you set yourself, such as your own version of
  75 Hard, from what you write and your synced exercise
- Makes a report you can share as a PDF

## Why is it paid in the App Store?

The App Store version has a free trial and then a paid plan. That pays for
the work of keeping Telltale going. The code here is the same app and is free
to use: you can build it yourself. Without a plan, people can still open,
search, export and back up everything they wrote.

## Run it

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.44.x.
Later versions can crash the on-device model, so the project is pinned and
has an `.fvmrc` for [FVM](https://fvm.app).

```bash
cd Frontend/advice_log
flutter pub get --enforce-lockfile
flutter test
flutter run
```

To run on an iPhone, open `ios/Runner.xcworkspace` in Xcode, then choose your
own team and your own bundle ID. The app's design is described in the
[app README](Frontend/advice_log/README.md).

## Help out

You don't have to write code. Testing, translating and telling us what is
missing from daily life with an illness all help. Start with
[CONTRIBUTING.md](CONTRIBUTING.md).

**Please never post your own health information, or anyone else's, in an issue
or a pull request.** Everything here is public. Use made-up examples.

Found a security or privacy problem? Report it privately: see
[SECURITY.md](SECURITY.md).

## Licence

The code is under the [Mozilla Public License 2.0](LICENSE). You may use,
change and share it, also in a paid app. If you share a version with changes
to these files, those files must stay open under the same licence.

Some parts have their own licence, such as the 3D anatomy (CC BY 4.0) and the
font (OFL 1.1): see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The licence doesn't cover the names Telltale and Loupewright or the app icon.
If you publish your own version, give it another name, icon and bundle ID, so
people know whose app they are trusting with their notes.
