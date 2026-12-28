# The Dyad analysis `MissionExplorer`: a pane in Dyad Studio with sliders for the design.
#
# Running the analysis compiles its model once and starts a small web server for this
# computer only. The page (explorer.html) asks it to check a design each time a slider
# moves.

using Sockets: Sockets, @ip_str, accept, listenany

_json(x::Bool) = string(x)
_json(x::Real) = isfinite(x) ? string(round(Float64(x); sigdigits = 6)) : "null"
_json(::Nothing) = "null"
_json(x::AbstractString) = '"' * escape_string(x) * '"'
_json(x::Union{AbstractVector, Tuple}) = "[" * join(_json.(x), ",") * "]"
_json(x::NamedTuple) = "{" * join(("\"$k\":$(_json(v))" for (k, v) in pairs(x)), ",") * "}"

"The design that the parameter values of a compiled mission model describe."
function design_from_model((; sys, prob))
    value(name) = Float64(prob.ps[getproperty(sys, name)])
    mode = round(Int, value(:pointing_mode))
    return MissionDesign(;
        name = "Design from the Dyad model",
        altitude_km = value(:altitude) / 1.0e3,
        sun_synchronous = value(:sun_synchronous) > 0.5,
        ltdn_hours = value(:ltdn_hours),
        inclination_deg = value(:inclination_deg),
        raan_deg = value(:raan_deg),
        mission_years = value(:mission_years),
        pointing = only(k for (k, v) in pairs(POINTING_MODES) if v == mode),
        array_area = value(:array_area),
        cell_efficiency = value(:cell_efficiency),
        degradation_per_year = value(:degradation_per_year),
        battery_capacity = value(:battery_capacity),
        battery_fade_per_year = value(:battery_fade_per_year),
        max_charge_rate = value(:max_charge_rate),
        bus_power = value(:bus_power),
        heater_power = value(:heater_power),
        payload_power = value(:payload_power),
        payload_duty = value(:payload_duty),
        shed_soc = value(:shed_soc),
        hosted_power = _has_hosted_power(sys) ? value(:hosted_power) : 0.0
    )
end

"Everything the page shows for one design."
function explorer_data(d::MissionDesign, req::PowerRequirements = PowerRequirements())
    ev = evaluate_design(d, req)
    aged = filter(c -> c.years == d.mission_years, ev.cases)
    worst = argmax(c -> c.max_depth_of_discharge, aged)
    sim = simulate_case(d; day = worst.day, years = d.mission_years, saveat = 30.0)
    return (;
        passed = feasible(ev),
        checks = [
            (;
                c.name, c.value, c.limit, c.unit, c.passed,
                upper = c.margin == c.limit - c.value,
            )
                for c in ev.checks
        ],
        mass = ev.mass.total,
        day = worst.day,
        minutes = sim.t ./ 60,
        array = sim.array_power,
        load = sim.load_demand,
        charge = 100 .* sim.soc,
        sunlit = sim.sunlit,
        lowest_charge = 100 * (1 - req.max_depth_of_discharge),
    )
end

"""
    MissionExplorerServer

The compiled model and the server that shows it. `close(server)` stops it.
"""
mutable struct MissionExplorerServer
    const model::Any
    const start::MissionDesign
    const server::Sockets.TCPServer
    const port::Int
    task::Task
    MissionExplorerServer(model, start, server, port) = new(model, start, server, port)
end
Base.isopen(x::MissionExplorerServer) = isopen(x.server)
# Waits for the background task: Julia crashes if it exits while another thread compiles.
function Base.close(x::MissionExplorerServer)
    close(x.server)
    return wait(x.task; throw = false)
end
address(x::MissionExplorerServer) = "http://localhost:$(x.port)"

# Sliders on the page: design field, label, unit, range, step
const EXPLORER_SLIDERS = (
    (
        field = "hosted_power", label = "Hosted payload",
        unit = "W", min = 0, max = 60, step = 1,
    ),
    (
        field = "battery_capacity", label = "Battery",
        unit = "Wh", min = 40, max = 400, step = 10,
    ),
    (
        field = "array_area", label = "Solar array",
        unit = "m²", min = 0.1, max = 3.0, step = 0.02,
    ),
    (
        field = "ltdn_hours", label = "Local time of orbit",
        unit = "h", min = 0, max = 24, step = 0.25,
    ),
    (
        field = "mission_years", label = "Mission life",
        unit = "yr", min = 0.5, max = 10, step = 0.5,
    ),
)

function explorer_setup(x::MissionExplorerServer)
    d = x.start
    sliders = [
        (; s..., value = getfield(d, Symbol(s.field)))
            for s in EXPLORER_SLIDERS
            if (s.field != "hosted_power" || _has_hosted_power(x.model.sys)) &&
            (s.field != "ltdn_hours" || d.sun_synchronous)
    ]
    return (;
        sliders, pointing = string(d.pointing),
        pointings = [
            (; key = string(k), label = POINTING_LABELS[k])
                for k in keys(POINTING_MODES)
        ],
    )
end

"The starting design with the values in a query such as `array_area=0.7&pointing=two_axis`."
function explorer_design(start::MissionDesign, query)
    changes = Dict{Symbol, Any}()
    for part in split(query, '&'; keepempty = false)
        key, text = split(part, '='; limit = 2)
        if key == "pointing"
            haskey(POINTING_MODES, Symbol(text)) || error("unknown array type $text")
            changes[:pointing] = Symbol(text)
        else
            slider = only(s for s in EXPLORER_SLIDERS if s.field == key)
            changes[Symbol(key)] = clamp(parse(Float64, text), slider.min, slider.max)
        end
    end
    return update(start; changes...)
end

function _respond(io, status, type, body)
    return write(
        io,
        "HTTP/1.1 $status\r\nContent-Type: $type; charset=utf-8\r\n",
        "Content-Length: $(sizeof(body))\r\n",
        "Cache-Control: no-store\r\nConnection: close\r\n\r\n", body
    )
end

function _serve(x::MissionExplorerServer, io)
    request = split(readline(io))
    while !isempty(readline(io))
    end      # skip the headers
    length(request) >= 2 && request[1] == "GET" ||
        return _respond(io, "400 Bad Request", "text/plain", "")
    path, query = [split(request[2], '?'; limit = 2); ""][1:2]
    return if path == "/"
        _respond(io, "200 OK", "text/html", read(joinpath(@__DIR__, "explorer.html")))
    elseif path == "/setup"
        _respond(io, "200 OK", "application/json", _json(explorer_setup(x)))
    elseif path == "/check"
        try
            data = explorer_data(explorer_design(x.start, query))
            _respond(io, "200 OK", "application/json", _json(data))
        catch err
            err isa Base.IOError && rethrow()
            message = first(sprint(showerror, err), 300)
            _respond(io, "400 Bad Request", "text/plain", message)
        end
    else
        _respond(io, "404 Not Found", "text/plain", "")
    end
end

function _answer_forever(x::MissionExplorerServer)
    clients = Set{Sockets.TCPSocket}()
    return @sync begin
        while isopen(x)
            io = try
                accept(x.server)
            catch
                isopen(x) ? rethrow() : break
            end
            push!(clients, io)
            @async try
                _serve(x, io)
            catch err
                err isa Union{Base.IOError, EOFError} ||
                    @error "Mission explorer request failed" exception = err
            finally
                close(io)
                delete!(clients, io)
            end
        end
        foreach(close, collect(clients))      # browsers keep unused connections open
    end
end

"""
    serve_mission_explorer(model; port = 8322)

Serve the page for a compiled mission model (see [`compile_mission_model`](@ref)) in the
background. Uses the next free port if `port` is taken.
"""
function serve_mission_explorer(model; port = 8322)
    start = design_from_model(model)
    # Check the starting design first: this compiles everything, so the page opens ready.
    with(() -> explorer_data(start), MISSION_MODEL => model)
    port, server = listenany(ip"127.0.0.1", port)
    x = MissionExplorerServer(model, start, server, Int(port))
    with(MISSION_MODEL => model) do
        x.task = errormonitor(Threads.@spawn _answer_forever(x))
    end
    atexit(() -> close(x))
    return x
end

# --- The Dyad analysis ---

struct MissionExplorerSolution <: DyadInterface.AbstractAnalysisSolution
    name::Symbol
    server::MissionExplorerServer
end

# Dyad Studio loads this package again for every run, which would forget a server kept in
# here. So the running one is kept in `Main`, as `mission_explorer_server`.
function _close_previous()
    invokelatest(isdefined, Main, :mission_explorer_server) || return
    return invokelatest(() -> close(Main.mission_explorer_server))
end

function DyadInterface.run_analysis(spec::PartialMissionExplorerAnalysisSpec)
    _close_previous()
    @info "Compiling the model. The first run can take a few minutes."
    model = compile_mission_model(spec.model, spec.overrides)
    server = serve_mission_explorer(model; spec.port)
    Core.eval(Main, :(global mission_explorer_server = $server))
    _open_pane(server)
    return MissionExplorerSolution(spec.name, server)
end

function DyadInterface.AnalysisSolutionMetadata(::MissionExplorerSolution)
    return DyadInterface.AnalysisSolutionMetadata(
        DyadInterface.ArtifactMetadata[], Symbol[]
    )
end

function Base.show(io::IO, ::MIME"text/plain", sol::MissionExplorerSolution)
    return print(
        io, sol.name,
        isopen(sol.server) ?
            ": open at $(address(sol.server)). `close(solution.server)` stops it." :
            ": stopped"
    )
end

struct _PaneHTML
    text::String
end
function Base.show(
        io::IO, ::MIME"application/vnd.julia-vscode.custompane+html", x::_PaneHTML
    )
    return print(io, x.text)
end

"Show the page in an editor tab if Julia runs in Dyad Studio; otherwise print its address."
function _open_pane(server::MissionExplorerServer)
    tab = MIME(
        "application/vnd.julia-vscode.custompane+html;" *
            "id=mission-explorer;title=\"Mission explorer\""
    )
    # The editor does not reload a tab given the same page twice, so each run gets its own
    # address.
    page = """
    <!DOCTYPE html>
    <html><body style="margin:0;padding:0;height:100vh;overflow:hidden">
    <iframe src="$(address(server))/?run=$(time_ns())"
      style="border:0;width:100%;height:100%"></iframe>
    </body></html>"""
    return try
        display(tab, _PaneHTML(page))
    catch err
        err isa MethodError || rethrow()
        println("Open $(address(server))")
    end
end
