# Visualizations

This folder contains visualizations for the space power workshop.

- `simple.jl` just shows the orbit of the satellite.
- `dashboard.jl` is an animated, interactive dashboard that shows the scenario that was shown in the workshop.  You can't change anything or tune any parameters.
- `dashboard_orbit.jl` TODO allow changing orbit, play button

## How to run

This environment targets **Dyad 3.6** (Julia 1.13), like the rest of the package.  Use the Julia that ships with Dyad Studio 3.6, e.g. the `dyad-3.6.0` juliaup channel shown below.

To set up, clone this repo and cd to its top level directory.  Then, run:
```bash
julia +dyad-3.6.0 --project=./scripts/visualization -e 'using Pkg; Pkg.resolve(); Pkg.instantiate()'
```

This will instantiate the environment.

Then, to run a dashboard, simply run that script:
```bash
julia +dyad-3.6.0 --startup=no --project=scripts/visualization scripts/visualization/dashboard.jl
```

The scripts download two image assets (the ESO sky mosaic and the NASA Blue Marble) to the working directory on first run.

If you want to interact, run it with `-i`.  Otherwise the Julia session will stop when you close the dashboard.
