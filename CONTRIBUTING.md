# Contributing to nats

Thanks for helping! nats is BinX's NATS client.

## Reporting a problem or an idea

Questions and open-ended ideas go to the [discussions board](https://github.com/orgs/binx-lang/discussions), shared by every BinX repository. For a bug or a concrete change, use the issue forms: they ask for what's needed to act on it (the smallest example, `binx --version`, your system). Search the issues first; it may already be there. A security problem goes to GitHub's private [Report a vulnerability](https://github.com/binx-packages/nats/security/advisories/new) form, never a public issue.

## Where things are

`nats.bx` is only the door: the `export` lines of what people use, and what each folder holds. The code is in the folders. What JetStream can do is in `jetstream/`, `keyvalue/` and `objects/`, inside `extend JetStream { ... }`; a new file of these is imported by `jetstream/contexts.bx`. A setting of an address goes in `connection/addresses.bx`, a stream's in `jetstream/stream_settings.bx`, a consumer's in `jetstream/consumer_settings.bx`. What people should call gets its name in the door.

## Pull requests

Every change comes with a test, and `./test.sh` passes (it starts NATS 2.12 in Docker and runs the tests against it). Format with `binx fmt`, and say what changed in the README.

For anything bigger than a fix, open an issue first. One pull request per change.

Everything else (how to behave, what makes a good change) is in the [BinX contributing guide](https://github.com/binx-lang/compiler/blob/main/CONTRIBUTING.md).

## License of contributions

This repository is licensed under the [Apache License, Version 2.0](LICENSE). By sending a pull request, you agree that your contribution is licensed the same way (section 5 of the license), including its patent grant. Only send code you wrote yourself, or code whose license allows it.
