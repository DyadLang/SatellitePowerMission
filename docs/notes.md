# Technical notes

These notes record what we learned about the power balance of a small satellite when a 25 W payload is added. The parameters and the parts of the model are in [`power-model.md`](power-model.md).

## Two checks that fail for different reasons

The requirement has two parts, and each part sizes a different component.

**The use in one orbit sizes the battery.** A hand calculation is sufficient:

`use = P_shadow · t_shadow / (η_d · C)`

P_shadow is the load in shadow and t_shadow is the time in shadow (35 min). η_d is the discharge efficiency (0.95). C is the capacity after 5 years (80% of the new value).

| Design | Load in shadow | By hand | Simulation |
|---|---:|---:|---:|
| Start design, no payload | 55 W | 26% | 26% |
| 25 W payload | 80 W | 38% | 38% |
| 25 W payload, 300 Wh | 80 W | 21% | 21% |
| 25 W payload, 230 Wh, 0.7 m² | 80 W | 27% | 27% |
| 40 W night camera | 95 W | 46% | 46% |

**The energy balance sizes the array.** The array must supply the loads in sunlight and replace the energy used in shadow. The regulator and the battery lose energy. For the 25 W payload with the start design, in the season with the lowest solar flux, one orbit gives:

| Energy in one orbit | Wh |
|---|---:|
| Array output after the regulator | 147.0 |
| Loads in sunlight | 102.6 |
| Loads in shadow, with the battery losses | 51.7 |
| **Deficit** | **7.3** |

A deficit of 7.3 Wh is only 5% of the array output. But it is a loss of 5.4% of the battery charge in each orbit by this calculation, and 5.2% in the simulation. After 5 orbits, the charge at the start of each shadow stays near 77%, because the satellite then switches off loads in each orbit.

The same balance gives a minimum array of 0.63 m². The search with the full simulation also gives 0.63 m².

## A larger battery hides the problem

The 300 Wh battery uses only 21% in one orbit, so it passes a check of one orbit with a large margin. It loses 2.7% of its charge in each orbit, because the deficit is the same 7.3 Wh. The satellite first switches off the payloads approximately 18 hours after the start.

**Simulate until the charge repeats, not only one orbit.**

The start design hides the problem in a different way. The fault protection switches off the payloads at 50% charge, so the battery stays above 42%. The visible effect is that the camera does only 87% of its work.

## The night camera needs no larger array

The 40 W camera uses more of the battery (46%) than the 25 W payload (38%). But it adds no load in sunlight, and the start design has an array 29% larger than the minimum. This margin fills the battery again. A 250 Wh battery is sufficient, with a use of 29.2%, which is close to the limit of 30%.

## The cold array gives a high peak but little energy

The array cools to -102 °C in shadow, and a cold cell is more efficient. At the end of the shadow, the output is 198 W, compared with 150 W at a constant temperature. The panel becomes warm quickly, so the peak adds only approximately 2% to the energy of the orbit. The peak is important for the regulator rating, but not for the array area.

## Model decisions

- **Mean camera power.** The camera uses 90 W for 35% of the sunlit time. The model uses the mean, 31.5 W.
- **Charge taper.** The charge power decreases to zero over the last 3% of charge. Thus, the battery does not reach 100% exactly, and the requirement is 98%.
- **Two worst dates.** The longest shadow is on day 152 and gives the largest use. The lowest solar flux is on day 186 and gives the smallest array output. The difference is small in this orbit, but not in all orbits.

## Numerical detail

- The solver is an explicit Runge-Kutta method of order 5, with a relative tolerance of 1e-7. The fastest physical effect is the heating of the array, which takes minutes, so the problem is not stiff.
- The results use 30 orbits. A run of three orbits finds a battery that does not fill, but the smallest array that it accepts can be approximately 2% too small.

## Verification

- The time in shadow agrees with a separate library to 0.5% (9 s in one orbit) on 25 dates. The model is always a little lower. We did not find the cause. Both use the same orbit and Sun position, so the comparison does not check them.
- The hand calculations above agree with the simulation. They use the same parameters, so they check the calculation and not the parameters.
- **Not verified:** nothing is compared with measured power, temperature or battery data.

## To change it

- **Battery capacity:** the use changes in proportion to 1/C. It does not change the energy balance.
- **Array area:** the final design is 11% larger than the minimum. The start design was 29% larger. To keep 29% costs approximately 0.3 kg more.

## Next steps

None of these is done.

1. **Compare the battery and array with flight telemetry.** Published data from one small satellite would test the energy balance, which decides the array. It needs a data set with known loads.
2. **Replace the constant ageing with a battery life model that depends on the depth of discharge.** The 30% limit is a rule. A life model would show if a use of 38% is acceptable for a shorter mission. It needs cycle test data of the cell.
3. **Add the voltage of the battery and the bus.** It would show if the bus stays in its voltage limits at the end of life. It needs the cell voltage and resistance against charge.
