# Mission Trade Explorer: serve the interactive trade space in the browser.
#
#   julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl
#
# then open http://localhost:8080 (set PORT to change the port). The first page load
# compiles the Dyad model (about a minute); later evaluations take a fraction of a second.

using WGLMakie, Bonito
include(joinpath(@__DIR__, "explorer.jl"))
using .MissionTradeExplorer
using SpacePowerWorkshop

WGLMakie.activate!()

# Compile the model and warm up the evaluation before the first visitor arrives
@info "Compiling the SatellitePowerSystem model…"
mission_model()
evaluate_design(reference_mission())

app = App(; title = "Mission Trade Explorer") do session
    fig = build_explorer()
    DOM.div(fig; style = "font-family: system-ui, sans-serif;")
end

port = parse(Int, get(ENV, "PORT", "8080"))
server = Bonito.Server(app, "127.0.0.1", port)
@info "Mission Trade Explorer running at http://localhost:$(port)"
wait(server)
