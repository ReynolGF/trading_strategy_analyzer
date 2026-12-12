defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Inference.Result do
  @moduledoc "Resultado inmutable de una corrida de forward chaining."

  defstruct facts: [],
            initial_facts: [],
            derived_facts: [],
            trace: [],
            unknown: [],
            conflicts: [],
            fired_rules: [],
            iterations: 0,
            status: :complete,
            limit: nil,
            rules: %{},
            options: %{},
            errors: []

  @type status :: :complete | :limit_reached | :invalid

  @type t :: %__MODULE__{
          facts: [TradingStrategyAnalyzer.PortfolioEngine.Core.Fact.t()],
          initial_facts: [TradingStrategyAnalyzer.PortfolioEngine.Core.Fact.t()],
          derived_facts: [TradingStrategyAnalyzer.PortfolioEngine.Core.Fact.t()],
          trace: [map()],
          unknown: [map()],
          conflicts: [map()],
          fired_rules: [term()],
          iterations: non_neg_integer(),
          status: status(),
          limit: term(),
          rules: map(),
          options: map(),
          errors: [term()]
        }

  def consistent?(%__MODULE__{conflicts: []}), do: true
  def consistent?(%__MODULE__{}), do: false

  def complete?(%__MODULE__{status: :complete}), do: true
  def complete?(%__MODULE__{}), do: false
end
