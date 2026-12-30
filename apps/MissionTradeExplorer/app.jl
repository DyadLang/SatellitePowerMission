# Mission Trade Explorer: serve the interactive trade space in the browser.
#
#   julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl
#
# then open http://localhost:8080 (set PORT to change the port). The trade and
# constellation studies are on http://localhost:8080/studies. The Dyad model compiles before
# the server starts, which takes a few minutes. Start it well before a demo.

using WGLMakie, Bonito
include(joinpath(@__DIR__, "explorer.jl"))
using .MissionTradeExplorer
using SatellitePowerMissionDemo

WGLMakie.activate!()

# Compile the model and warm up the evaluation before the first visitor arrives
@info "Compiling the SatellitePowerSystem model…"
mission_model()
evaluate_design(reference_mission())
evaluate_design(update(reference_mission(); hosted_power = 25.0))

page(; kwargs...) = App(; title = "Mission Trade Explorer") do session
    DOM.div(build_explorer(; kwargs...); style = "font-family: system-ui, sans-serif;")
end

port = parse(Int, get(ENV, "PORT", "8080"))
server = Bonito.Server(page(), "127.0.0.1", port)
route!(server, "/studies" => page(; studies = true,
    design = update(reference_mission(); planes = 3, sats_per_plane = 4)))
@info "Mission Trade Explorer running at http://localhost:$(port) (backup studies: /studies)"
wait(server)
