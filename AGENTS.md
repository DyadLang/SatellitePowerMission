# Instructions for AI agents

This is a Dyad 3.6 project. Read `CLAUDE.md` for the architecture and the full command list. The essentials:

- Edit the `.dyad` files in `dyad/`. Never edit `generated/`: the Dyad compiler writes it.
- After an edit, compile: `JULIAUP_CHANNEL=dyad-3.6.0 dyad compile .`
- Component tests take 2 to 4 minutes: `julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.test(test_args = ["components"])'`
- Each definition has its own file in `dyad/`, with the same name. The satellite is `SatellitePowerSystem`. Component tests, with hand-calculated answers, are the `*Test.dyad` files.
- A load connects to `pcu.bus`. The sunlight signal is `orbit.sunlit` (1 in sunlight, 0 in shadow).
- Give each new part a place on the diagram, in the `_links` metadata.
- The `mission` and `fleet` tests have fixed values for the reference satellite. They are expected to fail if you change `SatellitePowerSystem`.
