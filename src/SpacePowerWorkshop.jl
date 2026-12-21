module SpacePowerWorkshop

# Orbit data and the `theta_interp` / `sunlight_interp` interpolators used by
# the TempSensor component; must be defined before the generated definitions.
include("analysis/orbit_analysis.jl")

include("../generated/module.jl")

end # module SpacePowerWorkshop
