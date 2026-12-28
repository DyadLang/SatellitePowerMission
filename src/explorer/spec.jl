# What the Dyad analysis `PartialMissionExplorerAnalysis` takes. The generated code refers
# to these types, so this file is included before it.

using DyadInterface: DyadInterface
using ModelingToolkit: System
using Symbolics: Symbolics

abstract type AbstractPartialMissionExplorerAnalysisSpec <:
DyadInterface.AbstractAnalysisSpec end

Base.@kwdef struct PartialMissionExplorerAnalysisSpec{M} <:
    AbstractPartialMissionExplorerAnalysisSpec
    name::Symbol
    model::M
    port::Int = 8322
    overrides::Dict{Symbolics.SymbolicT, Symbolics.SymbolicT} = Dict{
        Symbolics.SymbolicT, Symbolics.SymbolicT,
    }()
    __system::Union{Nothing, System} = nothing
end
