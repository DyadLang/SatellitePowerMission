# What the Dyad analysis `MissionExplorerAnalysis` takes. The generated code refers to these
# types, so this file is included before it.

using DyadInterface: DyadInterface
using ModelingToolkit: System
using Symbolics: Symbolics

abstract type AbstractMissionExplorerAnalysisSpec <: DyadInterface.AbstractAnalysisSpec end

Base.@kwdef struct MissionExplorerAnalysisSpec{M} <: AbstractMissionExplorerAnalysisSpec
    name::Symbol
    model::M
    port::Int = 8322
    overrides::Dict{Symbolics.SymbolicT, Symbolics.SymbolicT} = Dict{Symbolics.SymbolicT, Symbolics.SymbolicT}()
    __system::Union{Nothing, System} = nothing
end
