# Offline test of the "Ask Claude" loop: a scripted transport stands in for the API, so
# this checks request shape, tool dispatch, error results, apply_design and rollback
# without credentials or network.
#
#   julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/test_assistant.jl [snapshot.png]

using CairoMakie, Test, JSON
include(joinpath(@__DIR__, "explorer.jl"))
using .MissionTradeExplorer
const MTE = MissionTradeExplorer

tool_use(id, name, input) = Dict("type" => "tool_use", "id" => id, "name" => name, "input" => input)
reply(content, stop) = JSON.parse(JSON.json(Dict("content" => content, "stop_reason" => stop)))

requests = Any[]
script = [
    # 1: two tools in parallel, with an (empty) thinking block that must be echoed back
    reply([Dict("type" => "thinking", "thinking" => "", "signature" => "sig"),
        tool_use("t1", "evaluate_design", Dict("changes" => Dict("array_area" => 0.4))),
        tool_use("t2", "size_component", Dict("component" => "array"))], "tool_use"),
    # 2: a small trade and a call with a bad field
    reply([tool_use("t3", "trade_study", Dict("x_field" => "array_area", "x_values" => [0.4, 0.6],
            "y_field" => "battery_capacity", "y_values" => [120, 160])),
        tool_use("t4", "evaluate_design", Dict("changes" => Dict("solar_sail" => 1)))], "tool_use"),
    # 3: load a design into the app, including a field without a widget
    reply([tool_use("t5", "apply_design", Dict("changes" => Dict("array_area" => 0.5, "heater_power" => 15)))], "tool_use"),
    # 4: the answer
    reply([Dict("type" => "text", "text" => "At 0.4 m² the design fails the depth-of-discharge requirement at end of life; the smallest array that meets every requirement is about 0.46 m². I loaded 0.5 m² with 15 W heaters.")], "end_turn"),
]
fake_transport(body) = (push!(requests, JSON.parse(JSON.json(body))); popfirst!(script))

out = isempty(ARGS) ? joinpath(tempdir(), "assistant_snapshot.png") : ARGS[1]
fig = build_explorer(; question = "What is the smallest array that works, and show me 0.5 m² with 15 W heaters.",
    assistant_transport = fake_transport)
save(out, fig; px_per_unit = 1)
println("Saved ", out)

@testset "Ask Claude loop" begin
    @test length(requests) == 4 && isempty(script)
    r1 = requests[1]
    @test r1["model"] == "claude-opus-5-5"
    @test r1["fallbacks"] == "default"
    @test r1["output_config"]["effort"] == "medium"
    @test !haskey(r1, "thinking")
    @test r1["system"][1]["cache_control"]["type"] == "ephemeral"
    sys = r1["system"][1]["text"]
    @test occursin("component SatellitePowerSystem", sys) && occursin("external component OrbitEnvironment", sys)
    @test occursin("function evaluate_design", sys)
    @test Set(t["name"] for t in r1["tools"]) ==
        Set(["evaluate_design", "size_component", "trade_study", "constellation_study", "season_scan", "apply_design"])
    q = r1["messages"][1]["content"][1]["text"]
    @test startswith(q, "<app_state>") && occursin("latest_on_screen_evaluation", q)

    # Round 2 request: assistant turn echoed unchanged, both results in one user message
    m = requests[2]["messages"]
    @test m[2]["role"] == "assistant" && m[2]["content"][1]["type"] == "thinking"
    res = m[3]["content"]
    @test length(res) == 2 && all(r -> r["type"] == "tool_result", res)
    ev = JSON.parse(res[1]["content"])
    @test ev["design"]["array_area"] == 0.4
    @test !ev["all_requirements_met"]
    sized = JSON.parse(res[2]["content"])
    @test 0.4 < sized["minimum"] < 0.5

    # Round 3: trade result and an error result for the bad field
    res = requests[3]["messages"][5]["content"]
    trade = JSON.parse(res[1]["content"])
    @test length(trade["points"]) == 4 && trade["lightest_feasible"] !== nothing
    @test get(res[2], "is_error", false) && occursin("solar_sail", res[2]["content"])

    # Round 4: apply_design moved the widgets and kept the non-widget field
    applied = JSON.parse(requests[4]["messages"][7]["content"][1]["content"])
    @test applied["loaded"]
    @test applied["evaluation"]["design"]["array_area"] ≈ 0.5
    @test applied["evaluation"]["design"]["heater_power"] == 15
end

@testset "Rollback and credentials" begin
    a = MTE.ClaudeAssistant((n, i) -> Dict(); transport = b -> reply([], "refusal"))
    text, _ = MTE.ask!(a, "hello", Dict())
    @test occursin("declined", text) && isempty(a.messages)

    a = MTE.ClaudeAssistant((n, i) -> Dict(); transport = b -> error("network down"))
    @test_throws ErrorException MTE.ask!(a, "hello", Dict())
    @test isempty(a.messages)

    withenv("ANTHROPIC_API_KEY" => nothing) do
        if Sys.which("ant") === nothing
            @test_throws MTE.AssistantError MTE.credential_header()
        end
    end
end
