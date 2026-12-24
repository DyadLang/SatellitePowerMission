# Live demo: can this satellite carry a customer's payload?

**Point:** one model of the whole satellite shows that the two obvious fixes both fail.

**Time:** about 8 minutes. **You need:** Dyad Studio and this repository. The browser app is an optional backup.

![The result: one new block, one new wire](../assets/satellite_with_hosted_payload.png)

## Before the call

1. In Dyad Studio, run the `MissionExplorer` analysis. It opens in a tab. The first run compiles the model, which can take a few minutes.
2. Put the tab next to the `SatellitePowerSystem` diagram.
3. Do the full edit below once and write down how long the rebuild takes. Then undo it.
4. Record a good run as a backup.

## Steps

1. **Ask the question.** "A customer wants to put a 25 W payload on this satellite. Can it carry it?"
2. **Show the model.** Open the `SatellitePowerSystem` diagram: orbit, array, battery, loads. Open `Battery` to show that the equations are readable.
3. **Show that it works today.** The `MissionExplorer` tab says "All requirements met". After 5 years, on the worst day, the lowest charge is about 74 %. The limit is 70 %.
4. **Make the edit.** Drag in a `HostedPayload` and connect its `bus` to `pcu.bus`. That is one block and one wire. In text:

   ```dyad
   hosted = HostedPayload(power = 25)
   # in relations:
   connect(pcu.bus, hosted.bus)
   ```

5. **Run `MissionExplorer` again.** It compiles the model you just changed. The tab now says "Requirements not met": the battery goes too low, and it no longer fills up in sunlight.
6. **Try the obvious fixes** with the **Battery** and **Solar array** sliders. Leave **Hosted payload** at 0, because your new block already adds the 25 W:

   | Fix | Result |
   |---|---|
   | Battery 300 Wh | Fails: the array cannot refill it |
   | Array 0.8 m² | Fails: the battery still goes too low |
   | Battery 230 Wh and array 0.7 m² | Works, for 0.9 kg more |

7. **Stop and ask.** "Which of your systems has a question like this?"

If the live edit fails, undo it and use the **Hosted payload** slider at 25 W in the tab you already have open. It gives the same result. To show the finished diagram, open `SatelliteWithHostedPayload`.

To show the plots in Dyad Studio itself, run `ReferenceMissionEndOfLife` and `HostedPayloadEndOfLife` and plot `battery.soc`.

## Say this plainly

- **Shown today:** the Dyad model, the orbit from an existing Julia library (SatelliteToolbox) used as a Dyad component, and a Dyad analysis that opens an interactive page on the same model.
- **Not shown today:** links to other mission analysis or systems engineering tools, SysML v2, FMU export of this model, hardware in the loop, and an AI agent that makes this edit.
- The page in the tab is custom code in this repository (`src/explorer/`), run by a Dyad analysis. It is not a built-in Dyad feature.

## Likely questions

- **How do you know it is right?** The component tests have answers worked out by hand, and eclipse times agree with a second method to 1 %. There is no comparison with flight data.
- **What does it leave out?** See "What the model leaves out" in the README.
- **Why does 25 W matter so much?** It runs at night too. The array must supply the night load as well, through a battery with losses.
