# Contributing to Telltale

Thank you for helping. You don't need to be a programmer.

## Ways to help

- **Tell us what is missing** from tracking your illness day to day
- **Test** the app and report what goes wrong
- **Translate or improve wording** in `Frontend/advice_log/assets/translations`
- **Fix or build** something. For anything large, open an issue first, so you
  don't spend time on something that can't go in

## Keep health information out

Issues, pull requests and test data are public forever. Use made-up people and
made-up notes. Check that screenshots don't show your own diary.

## What Telltale will not do

Telltale is a diary and not a medical device. That is a choice, and it decides
what can be added. We can't accept changes that:

- diagnose, name a possible condition or give a likely cause
- predict, score risk or raise an alarm about a trend
- say whether a reading is high, low or normal, also not with colours
- check doses, interactions or limits of medicines
- give treatment or self-care advice
- answer health questions with a language model

It may store, count, sort, show and summarise what the user wrote. Patterns
are always shown with their numbers and never as a cause.

In texts, use words such as diary, notes, count, summary and pattern. Avoid
diagnose, detect, monitor, predict, prevent, treat, risk and warning signs.

The fixed messages that point people to urgent care are sensitive. Always open
an issue before you change them.

## Privacy rules

- Nothing the user writes may leave the phone unless they share it themselves
- No analytics, tracking, ads or accounts
- Explain any new network request or package in the pull request
- Never put health details in notifications or logs

## Making a change

1. Fork the repository and make a branch.
2. In `Frontend/advice_log`, run:

   ```bash
   flutter pub get --enforce-lockfile
   flutter analyze
   flutter test
   ```

3. Add a test for what you changed. Texts need both English and Dutch; if you
   don't speak one of them, say so and we'll help.
4. Open a pull request that says what changed and why.

Don't rename stored keys, Hive fields or type numbers. People would lose access
to their diary.

One maintainer reviews everything, so it can take a while. A good idea can
still get a no.

## Licence of your work

By sending in a change, you confirm that you have the right to, and that it may
be shared under the [Mozilla Public License 2.0](LICENSE). If you used an AI
tool, check the result yourself and mention it in the pull request.
