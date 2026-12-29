# R.E.P.O. on a Mac, with mods

Sets up the Windows game R.E.P.O. on an Apple silicon Mac, through your normal Steam app, with
BepInEx and a pack of 13 mods. It uses [Hadron](https://github.com/Broyojo/hadron), which is free
and open source, so CrossOver is not needed.

**You need:** an Apple silicon Mac with macOS 27 or later, and a Steam account that owns
[R.E.P.O.](https://store.steampowered.com/app/3241660/)

Open Terminal and run:

```sh
curl -fsSL https://github.com/bseto/repo/archive/refs/heads/main.tar.gz | tar xz
cd repo-main
./setup.sh
```

It stops and tells you when it needs you: to sign in to Steam, allow a macOS permission, install
the game, and start it once. If anything interrupts it, run `./setup.sh` again and it carries on.

Everyone in a lobby should have the same mods. `./setup.sh --help` lists the options, such as
leaving out the potions.

**Know before you start:** Hadron is unofficial and changes your Steam app, which replaces Valve's
signature on it. [AGENTS.md](AGENTS.md) covers how to undo it, update the mods and fix problems.
