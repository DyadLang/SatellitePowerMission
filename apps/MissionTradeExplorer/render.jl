# Save static snapshots of the Mission Trade Explorer with CairoMakie: the main view, and
# the backup studies filled in for a three-plane constellation.
#
#   julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/render.jl [folder]

using CairoMakie
include(joinpath(@__DIR__, "explorer.jl"))
using .MissionTradeExplorer
using SatellitePowerMissionDemo

CairoMakie.activate!()
folder = isempty(ARGS) ? joinpath(@__DIR__, "..", "..", "assets") : ARGS[1]
main = joinpath(folder, "mission_trade_explorer.png")
save(main, build_explorer(); px_per_unit = 1)
println("Saved ", main)
# A three-plane sun-synchronous constellation of four satellites per plane
design = update(reference_mission(); planes = 3, sats_per_plane = 4)
backup = joinpath(folder, "mission_trade_studies.png")
save(backup, build_explorer(; design, studies = true, run_studies = true); px_per_unit = 1)
println("Saved ", backup)
