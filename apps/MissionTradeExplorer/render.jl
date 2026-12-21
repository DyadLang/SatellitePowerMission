# Save a static snapshot of the Mission Trade Explorer (reference mission, with the
# trade and constellation studies filled in) using CairoMakie.
#
#   julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/render.jl [out.png]

using CairoMakie
include(joinpath(@__DIR__, "explorer.jl"))
using .MissionTradeExplorer
using SpacePowerWorkshop

CairoMakie.activate!()
out = isempty(ARGS) ? joinpath(@__DIR__, "..", "..", "assets", "mission_trade_explorer.png") : ARGS[1]
# A three-plane sun-synchronous constellation of four satellites per plane
design = update(reference_mission(); planes = 3, sats_per_plane = 4)
@time fig = build_explorer(; design, run_studies = true)
save(out, fig; px_per_unit = 1)
println("Saved ", out)
