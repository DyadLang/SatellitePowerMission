# Ask Claude about the analysis: a natural-language question box for the explorer.
#
# Claude gets the full Dyad mission model and the Julia analysis layer as context
# (a cached system prompt), the app's current state with every question, and tools
# that run the actual analysis, so the numbers in its answers come from the model.
#
# There is no official Anthropic SDK for Julia, so this calls the Messages API over
# HTTP. Credentials: `ant auth login` (the app asks `ant` for a short-lived token), or
# ANTHROPIC_API_KEY.

using HTTP: HTTP
using JSON: JSON

const API_URL = "https://api.anthropic.com/v1/messages"
const API_VERSION = "2026-10-21"
const MODEL = "claude-opus-5-5"
const MAX_TOOL_ROUNDS = 12

const REPO_ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const CONTEXT_FILES = [
    "dyad/MissionOrbit.dyad", "dyad/MissionPower.dyad", "dyad/orbit_environment.jl",
    "src/mission/design.jl", "src/mission/simulate.jl", "src/mission/geometry.jl",
    "src/mission/evaluate.jl",
]

struct AssistantError <: Exception
    msg::String
end
Base.showerror(io::IO, e::AssistantError) = print(io, e.msg)

# ── System prompt ──────────────────────────────────────────────────────────────

const INSTRUCTIONS = """
You are the analysis assistant inside the Mission Trade Explorer, a web app for exploring \
the trade space of a small satellite's solar power subsystem. The people asking are \
mission and systems engineers.

The app runs a Dyad model of the satellite's power system and a Julia analysis layer on \
top of it; both are included below in full. You can run that analysis with your tools. \
Every number you state about a design should come from a tool result in this \
conversation or from the <app_state> block sent with the question. If a question needs a \
case that has not been run, run it. If it needs something the model does not represent \
(RF and communications, attitude control, structures, cost, detailed radiation effects \
beyond the linear degradation rate, and so on), say the model does not cover it instead \
of estimating.

Your answer appears as plain text in a small panel: no Markdown, no tables, no headings, \
no bullet characters. Lead with the answer, give the key numbers with units, and say which \
cases you ran (orbit, season day, beginning or end of life). Keep it to about 150 words \
unless the user asks for more detail. When it helps, explain the physics from the model \
and name the Dyad component involved, such as ArrayPointing or PowerControlUnit.

Tool changes are relative to the design currently shown in the app. Use apply_design \
only when the user asks to see or load a design in the app; it moves the sliders and \
re-runs the on-screen evaluation.
"""

function system_prompt()
    io = IOBuffer()
    print(io, INSTRUCTIONS, "\n# Model and analysis sources\n")
    for f in CONTEXT_FILES
        path = joinpath(REPO_ROOT, f)
        isfile(path) || continue
        print(io, "\n<file path=\"", f, "\">\n", read(path, String), "\n</file>\n")
    end
    String(take!(io))
end

# ── Tools ──────────────────────────────────────────────────────────────────────

# Design fields Claude may change: type, lower and upper bounds
const DESIGN_FIELDS = Dict{String, Tuple{Symbol, Any, Any}}(
    "altitude_km" => (:real, 300.0, 2000.0),
    "sun_synchronous" => (:bool, nothing, nothing),
    "ltdn_hours" => (:real, 0.0, 24.0),
    "inclination_deg" => (:real, 0.0, 180.0),
    "raan_deg" => (:real, 0.0, 360.0),
    "mission_start" => (:date, nothing, nothing),
    "mission_years" => (:real, 0.0, 20.0),
    "pointing" => (:pointing, nothing, nothing),
    "array_area" => (:real, 0.01, 20.0),
    "cell_efficiency" => (:real, 0.05, 0.40),
    "degradation_per_year" => (:real, 0.0, 0.2),
    "battery_capacity" => (:real, 5.0, 5000.0),
    "max_charge_rate" => (:real, 0.05, 3.0),
    "bus_power" => (:real, 0.0, 1000.0),
    "heater_power" => (:real, 0.0, 500.0),
    "payload_power" => (:real, 0.0, 2000.0),
    "payload_duty" => (:real, 0.0, 1.0),
    "shed_soc" => (:real, 0.0, 1.0),
    "planes" => (:int, 1, 12),
    "sats_per_plane" => (:int, 1, 50),
)
const TRADE_AXES = ["array_area", "battery_capacity", "altitude_km", "ltdn_hours",
    "inclination_deg", "mission_years", "cell_efficiency", "bus_power", "heater_power",
    "payload_power", "payload_duty"]

const CHANGES_SCHEMA = Dict(
    "type" => "object",
    "description" => "Changes relative to the design currently shown in the app; omit a field to keep its current value.",
    "additionalProperties" => false,
    "properties" => Dict(
        "altitude_km" => Dict("type" => "number", "description" => "Mean altitude, km"),
        "sun_synchronous" => Dict("type" => "boolean", "description" => "Sun-synchronous orbit: inclination and node follow from altitude and LTDN"),
        "ltdn_hours" => Dict("type" => "number", "description" => "Local time of the descending node, hours (sun-synchronous only)"),
        "inclination_deg" => Dict("type" => "number", "description" => "Inclination, degrees (when not sun-synchronous)"),
        "raan_deg" => Dict("type" => "number", "description" => "Node at mission start, degrees (when not sun-synchronous)"),
        "mission_start" => Dict("type" => "string", "description" => "Mission start date, YYYY-MM-DD"),
        "mission_years" => Dict("type" => "number", "description" => "Mission duration, years; sets end-of-life degradation"),
        "pointing" => Dict("type" => "string", "enum" => [String(k) for k in keys(POINTING_MODES)],
            "description" => "Array pointing / configuration"),
        "array_area" => Dict("type" => "number", "description" => "Solar array area, m²"),
        "cell_efficiency" => Dict("type" => "number", "description" => "Cell efficiency at beginning of life (0.295 = 29.5 %)"),
        "degradation_per_year" => Dict("type" => "number", "description" => "Array power loss per year (fraction)"),
        "battery_capacity" => Dict("type" => "number", "description" => "Battery capacity, Wh"),
        "max_charge_rate" => Dict("type" => "number", "description" => "Maximum charge rate, C"),
        "bus_power" => Dict("type" => "number", "description" => "Bus housekeeping power, W"),
        "heater_power" => Dict("type" => "number", "description" => "Eclipse heater power, W"),
        "payload_power" => Dict("type" => "number", "description" => "Payload power while operating, W"),
        "payload_duty" => Dict("type" => "number", "description" => "Payload duty cycle in sunlight (fraction)"),
        "shed_soc" => Dict("type" => "number", "description" => "State of charge below which the payload is shed (fraction)"),
        "planes" => Dict("type" => "integer", "description" => "Number of orbital planes"),
        "sats_per_plane" => Dict("type" => "integer", "description" => "Satellites per plane"),
    ),
)

_tool(name, description, properties, required = String[]) = Dict(
    "name" => name, "description" => description,
    "input_schema" => Dict("type" => "object", "additionalProperties" => false,
        "properties" => properties, "required" => required))

const TOOLS = [
    _tool("evaluate_design",
        "Simulate a design at its worst-case seasons (longest eclipse, extreme beta angles, aphelion) at beginning and end of life, and check the power requirements. Returns each requirement's worst value, limit, margin and worst case, the power-subsystem mass, and metrics for every simulated case. Takes about 0.1 s.",
        Dict("changes" => CHANGES_SCHEMA)),
    _tool("size_component",
        "Find the smallest solar array area (m²) or battery capacity (Wh) that meets all requirements, keeping everything else fixed, by bisection over full evaluations. Returns null if nothing up to 8 m² or 2000 Wh works. Takes a few seconds.",
        Dict("component" => Dict("type" => "string", "enum" => ["array", "battery"]), "changes" => CHANGES_SCHEMA),
        ["component"]),
    _tool("trade_study",
        "Evaluate a grid of designs over two design fields. Returns, for every grid point, whether all requirements are met, the binding requirement, and the power-subsystem mass, plus the lightest feasible point. About 0.1 s per point; at most 8 values per axis.",
        Dict("x_field" => Dict("type" => "string", "enum" => TRADE_AXES),
            "x_values" => Dict("type" => "array", "items" => Dict("type" => "number"), "minItems" => 1, "maxItems" => 8),
            "y_field" => Dict("type" => "string", "enum" => TRADE_AXES),
            "y_values" => Dict("type" => "array", "items" => Dict("type" => "number"), "minItems" => 1, "maxItems" => 8),
            "changes" => CHANGES_SCHEMA),
        ["x_field", "x_values", "y_field", "y_values"]),
    _tool("constellation_study",
        "Evaluate every orbital plane of a constellation built from the design (sun-synchronous planes spread in local time over 12 hours, inclined planes spread in node over 360°). Optionally sizes the array each plane needs. Returns per-plane results and fleet power-subsystem mass for the current design, one design sized for the worst plane, and arrays tailored per plane. With sizing it takes several seconds per plane.",
        Dict("size_arrays" => Dict("type" => "boolean", "description" => "Also find the minimum array per plane (slower)"),
            "changes" => CHANGES_SCHEMA)),
    _tool("season_scan",
        "Beta angle, eclipse duration and solar flux over the first year of the mission for a design's orbit (SatelliteToolbox), and the critical days the evaluation simulates. Fast.",
        Dict("changes" => CHANGES_SCHEMA)),
    _tool("apply_design",
        "Load a design into the app: moves the sliders and menus and re-runs the on-screen evaluation. Use only when the user asks to see or load a design.",
        Dict("changes" => CHANGES_SCHEMA), ["changes"]),
]

# ── Design changes and result summaries ────────────────────────────────────────

"Apply validated `changes` (a JSON object) to design `d`; throws ArgumentError on bad input."
function apply_changes(d::MissionDesign, changes)
    changes === nothing && return d
    kw = Pair{Symbol, Any}[]
    for (k, v) in pairs(changes)
        key = String(k)
        haskey(DESIGN_FIELDS, key) || throw(ArgumentError("Unknown design field `$key`"))
        kind, lo, hi = DESIGN_FIELDS[key]
        val = if kind == :real
            v isa Real && !(v isa Bool) || throw(ArgumentError("`$key` must be a number"))
            Float64(v)
        elseif kind == :int
            v isa Real && !(v isa Bool) && isinteger(v) || throw(ArgumentError("`$key` must be an integer"))
            Int(v)
        elseif kind == :bool
            v isa Bool || throw(ArgumentError("`$key` must be true or false"))
            v
        elseif kind == :pointing
            s = Symbol(v)
            haskey(POINTING_MODES, s) || throw(ArgumentError("`pointing` must be one of $(join(keys(POINTING_MODES), ", "))"))
            s
        else # :date
            try Date(String(v)) catch; throw(ArgumentError("`$key` must be a date YYYY-MM-DD")) end
        end
        if lo !== nothing && !(lo <= val <= hi)
            throw(ArgumentError("`$key` = $val is outside the supported range $lo to $hi"))
        end
        push!(kw, Symbol(key) => val)
    end
    update(d; kw...)
end

_r(x::Real) = round(Float64(x); sigdigits = 4)
_r(::Nothing) = nothing

design_dict(d::MissionDesign) = Dict{String, Any}(
    String(f) => (v = getfield(d, f); v isa Symbol || v isa Date ? string(v) : v isa Real && !(v isa Bool) ? _r(v) : v)
    for f in fieldnames(MissionDesign) if f != :name)

requirements_dict(r::PowerRequirements) = Dict{String, Any}(
    String(f) => getfield(r, f) for f in fieldnames(PowerRequirements))

function evaluation_dict(ev::MissionEvaluation)
    d = ev.design
    Dict{String, Any}(
        "design" => design_dict(d),
        "all_requirements_met" => feasible(ev),
        "requirements" => [Dict{String, Any}(
            "name" => c.name, "worst_value" => _r(c.value), "limit" => _r(c.limit), "unit" => c.unit,
            "met" => c.passed, "margin" => _r(c.margin), "worst_case_day" => Int(c.worst_day),
            "worst_case_life" => c.worst_years > 0 ? "end of life ($(c.worst_years) yr)" : "beginning of life")
            for c in ev.checks],
        "power_subsystem_mass_kg" => Dict(String(k) => _r(v) for (k, v) in pairs(ev.mass)),
        "cases" => [Dict{String, Any}(String(k) => (v isa Real ? _r(v) : v) for (k, v) in pairs(c))
            for c in ev.cases],
        "case_notes" => "day = days after mission start; years = array age (0 = beginning of life); powers in W, energy in Wh, temperatures in °C, eclipse_min = eclipse minutes per orbit; recharge_soc = lowest per-orbit peak state of charge",
    )
end

function binding_requirement(ev::MissionEvaluation)
    failed = filter(c -> !c.passed, ev.checks)
    isempty(failed) ? nothing : failed[argmin([c.margin / max(abs(c.limit), 1.0) for c in failed])].name
end

function trade_dict(ts)
    xs, ys = ts.x.second, ts.y.second
    points = Dict{String, Any}[]
    best = nothing
    for (i, x) in enumerate(xs), (j, y) in enumerate(ys)
        ev = ts.evaluations[i, j]
        p = Dict{String, Any}(String(ts.x.first) => _r(x), String(ts.y.first) => _r(y),
            "all_requirements_met" => feasible(ev), "mass_kg" => _r(ev.mass.total),
            "failed_requirement" => binding_requirement(ev),
            "max_depth_of_discharge_pct" => _r(ev.checks[1].value))
        push!(points, p)
        if feasible(ev) && (best === nothing || ev.mass.total < best["mass_kg"])
            best = p
        end
    end
    Dict{String, Any}("x_field" => String(ts.x.first), "y_field" => String(ts.y.first),
        "points" => points, "lightest_feasible" => best,
        "base_design" => design_dict(ts.evaluations[1, 1].design))
end

function constellation_dict(cs)
    Dict{String, Any}(
        "satellites" => cs.satellites,
        "all_planes_meet_requirements" => cs.all_feasible,
        "planes" => [Dict{String, Any}(
            "plane" => p.name, "ltdn_hours" => _r(p.ltdn_hours), "raan_deg" => _r(p.raan_deg),
            "all_requirements_met" => feasible(e), "failed_requirement" => binding_requirement(e),
            "max_depth_of_discharge_pct" => _r(e.checks[1].value),
            "min_array_area_m2" => _r(A)) for (p, e, A) in zip(cs.planes, cs.evaluations, cs.required_area)],
        "fleet_power_mass_kg_current_design" => _r(cs.fleet_power_mass),
        "common_array_area_m2_for_worst_plane" => _r(cs.common_array_area),
        "fleet_power_mass_kg_common_design" => _r(cs.fleet_power_mass_common),
        "fleet_power_mass_kg_tailored_per_plane" => _r(cs.fleet_power_mass_tailored),
    )
end

function season_dict(d::MissionDesign)
    s = season_scan(d)
    period_min = mission_period(d) / 60
    every = 1:15:length(s.days)          # one sample a month
    Dict{String, Any}(
        "design" => design_dict(d),
        "orbital_period_min" => _r(period_min),
        "beta_deg_range" => _r.(collect(extrema(s.beta_deg))),
        "eclipse_min_per_orbit_range" => _r.(collect(extrema(s.eclipse_fraction .* period_min))),
        "critical_days_simulated" => critical_days(d),
        "monthly_samples" => [Dict("day" => s.days[k], "beta_deg" => _r(s.beta_deg[k]),
            "eclipse_min" => _r(s.eclipse_fraction[k] * period_min), "flux_ratio" => _r(s.flux_ratio[k]))
            for k in every],
    )
end

# ── Messages API over HTTP ─────────────────────────────────────────────────────

"Request headers carrying credentials: ANTHROPIC_API_KEY, else a token from `ant auth login`."
function credential_header()
    key = get(ENV, "ANTHROPIC_API_KEY", "")
    isempty(key) || return "x-api-key" => key
    ant = Sys.which("ant")
    if ant !== nothing
        token = try
            strip(read(`$ant auth print-credentials --access-token`, String))
        catch
            ""
        end
        isempty(token) || return "Authorization" => "Bearer $token"
    end
    throw(AssistantError("No Claude API credentials. Run `ant auth login` (or set ANTHROPIC_API_KEY) and restart the app."))
end

"POST a Messages API request; returns the parsed response. Retries rate limits and overloads twice."
function http_transport(body)
    payload = JSON.json(body)
    for attempt in 1:3
        headers = ["content-type" => "application/json", "anthropic-version" => API_VERSION,
            "anthropic-beta" => "server-side-fallback-2026-07-01", credential_header()]
        resp = HTTP.post(API_URL, headers, payload; status_exception = false, request_timeout = 600)
        data = try JSON.parse(String(resp.body)) catch; nothing end
        resp.status == 200 && data !== nothing && return data
        if resp.status in (429, 500, 529) && attempt < 3
            wait_s = something(tryparse(Float64, String(HTTP.header(resp, "retry-after", ""))), 2.0^attempt)
            sleep(min(wait_s, 30))
            continue
        end
        msg = data isa AbstractDict && haskey(data, "error") ? string(data["error"]["message"]) : String(resp.body)
        throw(AssistantError("Claude API error $(resp.status): $msg"))
    end
end

"""
    ClaudeAssistant(run_tool; transport = http_transport)

A conversation with Claude about the analysis. `run_tool(name, input)` runs one tool
and returns its result as a JSON-serialisable value (or throws). The history is
append-only, as the API requires; a turn that fails is rolled back whole.
"""
mutable struct ClaudeAssistant
    messages::Vector{Any}
    system::Vector{Any}
    run_tool::Function
    transport::Function
end

ClaudeAssistant(run_tool; transport = http_transport) = ClaudeAssistant(Any[],
    Any[Dict("type" => "text", "text" => system_prompt(), "cache_control" => Dict("type" => "ephemeral"))],
    run_tool, transport)

reset!(a::ClaudeAssistant) = (empty!(a.messages); a)

request_body(a::ClaudeAssistant) = Dict(
    "model" => MODEL, "max_tokens" => 16000,
    "output_config" => Dict("effort" => "medium"),
    "fallbacks" => "default",
    "system" => a.system, "tools" => TOOLS, "messages" => a.messages)

"Content to echo back: after a mid-output fallback, drop model-internal blocks before the last `fallback` block."
function echo_content(content)
    k = findlast(b -> get(b, "type", "") == "fallback", content)
    k === nothing && return content
    internal = ("thinking", "redacted_thinking", "tool_use", "server_tool_use")
    [b for (i, b) in enumerate(content) if i >= k || !(get(b, "type", "") in internal)]
end

"""
    ask!(assistant, question, app_state; progress = identity) -> (answer, tools_used)

Ask a question. `app_state` (a Dict) is sent with it; `progress(msg)` is called as
tools run.
"""
function ask!(a::ClaudeAssistant, question::AbstractString, app_state; progress = identity)
    start = length(a.messages)
    push!(a.messages, Dict("role" => "user", "content" => [Dict("type" => "text",
        "text" => "<app_state>\n$(JSON.json(app_state))\n</app_state>\n\n$(strip(question))")]))
    tools_used = String[]
    try
        for _ in 1:MAX_TOOL_ROUNDS
            resp = a.transport(request_body(a))
            stop = get(resp, "stop_reason", "")
            if stop == "refusal"
                resize!(a.messages, start)
                return ("Claude declined to answer this question.", tools_used)
            end
            content = echo_content(resp["content"])
            calls = [b for b in content if get(b, "type", "") == "tool_use"]
            if stop == "max_tokens" && !isempty(calls)
                resize!(a.messages, start)
                return ("The answer was cut off before Claude finished; try a narrower question.", tools_used)
            end
            push!(a.messages, Dict("role" => "assistant", "content" => content))
            if stop == "tool_use"
                results = Any[]
                for c in calls
                    push!(tools_used, c["name"])
                    progress("Claude is running $(c["name"])…")
                    result = try
                        Dict("type" => "tool_result", "tool_use_id" => c["id"],
                            "content" => JSON.json(a.run_tool(c["name"], c["input"])))
                    catch err
                        Dict("type" => "tool_result", "tool_use_id" => c["id"], "is_error" => true,
                            "content" => sprint(showerror, err))
                    end
                    push!(results, result)
                end
                push!(a.messages, Dict("role" => "user", "content" => results))
                progress("Claude is reading the results…")
                continue
            end
            stop == "pause_turn" && continue
            text = join((b["text"] for b in content if get(b, "type", "") == "text"), "\n")
            return (strip(text), tools_used)
        end
        resize!(a.messages, start)
        return ("Stopped after $(MAX_TOOL_ROUNDS) rounds of analysis without an answer; try a narrower question.", tools_used)
    catch
        resize!(a.messages, start)
        rethrow()
    end
end
