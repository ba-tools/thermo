# Contributing to Thermo

Thank you for helping. Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Bugs and ideas

Open an [issue](https://github.com/ba-tools/thermo/issues). For a bug, say what you did, what you
expected and what happened, with your Thermo and macOS versions and your Mac's model. Readings from
Intel Macs are especially useful: they haven't been checked yet.

Issues are public: take out anything private from logs and screenshots first. Report a security
problem privately instead, as [SECURITY.md](SECURITY.md) describes.

## Code

Pull requests are welcome. For anything bigger than a small fix, open an issue first so we can agree
on it. Keep each pull request to one change, and run the checks below.

```sh
./tests/run.sh     # sensor and scheduling checks; needs no sensors
./build.sh         # builds build/Thermo.app for Apple silicon and Intel
```

You need full Xcode. `./tests/verify-ui.sh` also checks the dashboard, in a signed-in Mac session; the
[test instructions](tests/README.md) explain it.

Releases are made by the maintainers, as the [release guide](RELEASING.md) describes.

By sending a pull request you agree that your change is published under the [MIT License](LICENSE).
