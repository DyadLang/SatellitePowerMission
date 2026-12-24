# Live demo: can this satellite carry a customer's payload?

**Point:** one model of the whole satellite shows that the two obvious fixes both fail.

**Time:** about 8 minutes. **You need:** Dyad Studio, this repository, and the app as a backup.

![The result: one new block, one new wire](../assets/satellite_with_hosted_payload.png)

## Before the call

1. Start the app and open http://localhost:8080. Compiling can take a few minutes.
2. In Dyad Studio, open `SatellitePowerSystem` and run `ReferenceMissionEndOfLife` once, so the session is warm.
3. Do the full edit below once and write down how long the rebuild takes. Then undo it.
4. Record a good run as a backup.

## Steps

1. **Ask the question.** "A customer wants to put a 25 W payload on this satellite. Can it carry it?"
2. **Show the model.** Open the `SatellitePowerSystem` diagram: orbit, array, battery, loads. Open `Battery` to show that the equations are readable.
3. **Show that it works today.** Run `ReferenceMissionEndOfLife` and plot `battery.soc`. After 5 years, on the worst day, the lowest charge is about 74 %. The limit is 70 %.
4. **Make the edit.** Drag in a `HostedPayload` and connect its `bus` to `pcu.bus`. That is one block and one wire. In text:

   ```dyad
   hosted = HostedPayload(power = 25)
   # in relations:
   connect(pcu.bus, hosted.bus)
   ```

5. **Run it again.** The lowest charge falls to about 57 %, and the battery no longer fills up in sunlight.
6. **Try the obvious fixes**, here or in the app (**Hosted payload** slider at 25 W):

   | Fix | Result |
   |---|---|
   | Battery 300 Wh | Fails: the array cannot refill it |
   | Array 0.8 m² | Fails: the battery still goes too low |
   | Battery 230 Wh and array 0.7 m² | Works, for 0.9 kg more |

7. **Stop and ask.** "Which of your systems has a question like this?"

If the live edit fails, open `SatelliteWithHostedPayload` and run `HostedPayloadEndOfLife`. It is the same model, already built.

## Say this plainly

- **Shown today:** the Dyad model, the orbit from an existing Julia library (SatelliteToolbox) used as a Dyad component, and a web app that runs the same model.
- **Not shown today:** links to STK or Cameo, SysML v2, FMU export of this model, hardware in the loop, and an AI agent that makes this edit.
- The app is Julia code that calls the Dyad model. It is not part of Dyad.

## Likely questions

- **How do you know it is right?** The component tests have answers worked out by hand, and eclipse times agree with a second method to 1 %. There is no comparison with flight data.
- **What does it leave out?** See "What the model leaves out" in the README.
- **Why does 25 W matter so much?** It runs at night too. The array must supply the night load as well, through a battery with losses.
