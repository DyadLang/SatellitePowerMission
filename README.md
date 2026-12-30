# SatellitePowerMissionDemo

<img src="./assets/icon.svg" width="96" align="right"/>

![The MissionExplorer pane: sliders for the design, a scorecard of requirements, and plots of battery charge and power](docs/images/explorer.png)

*The `MissionExplorer` analysis with the payload added: the satellite no longer meets every requirement.*

<!-- story:start sources=50e91135a193 body=da69c3367f1e - generated from deck/deck.json; edit that and build the deck again -->
**Satellite Power System: Effect of an Added Payload.** One Dyad model of the orbit, the solar array, the heat and the battery.

## Problem

A satellite with a camera must also supply a new 25 W payload, day and night, for 5 years. In shadow, the battery supplies all loads. In sunlight, the array must supply the loads and fill the battery. Larger parts add mass.

**Requirement:** After 5 years, in the worst season, each orbit uses 30% of the battery or less and fills the battery to 98% or more. The existing camera does 99% or more of its work.

## Model

A typical Earth observation satellite at 550 km. The new payload connects to the power bus.

![Satellite with payload diagram](media/diagrams/sat.png)

## Result

**The satellite can supply the 25 W payload with a 230 Wh battery and a 0.7 m² array.**

![Battery charge against time](media/readme-result.svg)

| Result | Value |
|---|---|
| Battery used in one orbit, after 5 years, in the worst season (limit 30%) | 27 % |
| Added battery and array mass, from assumed unit masses | 0.9 kg |
| More mass for each 10 W, between the lightest designs that pass | 0.4 kg |

Each orbit fills the battery again, and the existing camera does all its work. A larger battery alone does not fill again. A larger array alone uses 38% of the battery. The array is 11% larger than the minimum. It was 29% larger before. No flight data checks this prediction.

**Limits:** No measured data for the power, the temperature or the battery. The values for ageing, efficiency and mass are assumptions.

**Technical notes:** [`docs/notes.md`](docs/notes.md) discusses the model, the decisions behind it and what we learned.
<!-- story:end -->

## Getting started

1. [Download and install Dyad Studio](https://juliahub.com/products/dyad-download), then sign in
   with a JuliaHub account. This demo needs Dyad 3.6.
2. Get this demo, which is also part of the
   [DyadDemos](https://github.com/DyadLang/DyadDemos) collection:

   ```sh
   git clone https://github.com/DyadLang/SatellitePowerMissionDemo.git
   ```

3. Open the `SatellitePowerMissionDemo` folder in Dyad Studio.
4. Run the `MissionExplorer` analysis. It opens a tab with sliders for the payload, battery, solar
   array, orbit and mission life. The first run compiles the model and can take a few minutes.
   After that, the requirements and plots update when you move a slider.

For a tour first, download the [slides](docs/mission-deck.html) and open them in a browser.

To add a payload to the model yourself, open the `SatellitePowerSystem` diagram, add a
`HostedPayload` block and connect its `bus` to the `bus` of `pcu`. Then run `MissionExplorer` again,
with its **Hosted payload** slider at 0 W, because the block already draws its own 25 W.

## What the model leaves out

- **No flight or test data.** There is no measured power, temperature or battery charge for this satellite. The shadow comparison uses [SatelliteAnalysis](https://github.com/JuliaSpace/SatelliteAnalysis.jl).
- **Assumed aging:** 2.75 % per year for the array and 4.4 % per year for the battery. Use your own cell data.
- **Assumed masses.** The 2 kg array drive can decide which array type is lightest.
- **Average payload power.** The model uses 90 W × 35 % duty, not the 90 W pulses.
- **Body-mounted panels:** Earth heat on the front face is not included. The model also assumes that the array always delivers its maximum power, which makes a panel cooler than one with a full battery and unused power.
- **Room for the panel.** The model does not check that a large body-mounted panel (above 1 m² for some planes) fits on a small satellite.
- **Watts, not volts.** The mission model has no bus voltage. The workshop's `SolarPanel` model has electrical pins.
- **Three orbits.** The checks simulate three orbits. That catches a battery that runs down, but the smallest array from `size_array` can be about 2 % too small.
- "Payload energy delivered" cannot fail before the battery limit does, with the default settings.

## Use it from Julia

Dyad Studio installs the `dyad-3.6.0` Julia channel. In the repository folder:

```sh
export JULIA_PKG_SERVER="https://juliahub.com"   # Dyad Studio sets this for you
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project
```

```julia
using SatellitePowerMissionDemo

d = reference_mission()
ev = evaluate_design(d)                        # requirement scorecard at worst cases
size_array(d)                                  # smallest array that closes, m²
size_battery(d)                                # smallest battery that closes, Wh (when new)
evaluate_design(update(d; hosted_power = 25))  # with a customer's payload on board
update(d; pointing = :body_orbit_normal) |> size_array

ts = trade_study(d; x = :array_area => 0.3:0.1:1.2,
                    y = :battery_capacity => 80:20:240)
map(feasible, ts.evaluations)

cs = constellation_study(update(d; planes = 3, sats_per_plane = 4))
cs.common, cs.tailored                         # best single design, and best design per plane
cs.fleet_power_mass_common, cs.fleet_power_mass_tailored
```

The first evaluation compiles the model. This takes from one to a few minutes, depending on the computer. After that, a full evaluation (six cases) takes well under a second.

`MissionExplorer()` also runs here, and prints an address to open in a browser.

## More detail

- [`docs/power-model.md`](docs/power-model.md): the mission, the requirements, the parts of the model, the designs compared, the night camera request, the larger browser app and the original workshop
- [`docs/notes.md`](docs/notes.md): technical notes on the energy balance, the decisions and the next steps

## Working on this demo

```
dyad/                       Dyad source, one file for each component, test and analysis
generated/                  written by the Dyad compiler; do not edit
src/mission/                requirements, sizing, trades, constellations
src/explorer/               the MissionExplorer pane
src/analysis/               orbit data for the workshop parts
apps/MissionTradeExplorer/  browser app (own environment)
scripts/                    workshop demo and visualization (own environments)
test/                       tests
```

After changing a `.dyad` file, run `dyad compile .`, or let Dyad Studio do it on save. Run the tests with:

```sh
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.test()'
```

Pass `test_args=["mission"]` to run one group: `components`, `mission`, `fleet` or `explorer`.
