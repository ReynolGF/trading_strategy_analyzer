defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.DefaultRulesTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.{Fact, Inference}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Rules.DefaultRules

  defp fact(subject, predicate, object) do
    Fact.new(%{subject: subject, predicate: predicate, object: object})
  end

  defp number(subject, predicate, value) do
    Fact.new(%{subject: subject, predicate: predicate, value: Decimal.new(value)})
  end

  defp base_facts(overrides \\ %{}) do
    id = "strategy-1"
    subject = {:strategy, id}

    facts = [
      fact(subject, :status, :active),
      fact(subject, :category, :trend_following),
      fact(subject, :evidence_status, :complete),
      fact(subject, :data_freshness, :fresh),
      fact(subject, :supported_regime, :bullish),
      fact(subject, :market_trend, :bullish),
      number(subject, :max_drawdown, "10"),
      number(subject, :sharpe, "1.2"),
      number(subject, :volatility, "2.0"),
      number({:policy, :portfolio}, :max_strategy_drawdown, "60"),
      number({:policy, :portfolio}, :warning_strategy_drawdown, "30"),
      number({:policy, :portfolio}, :warning_volatility, "4"),
      number({:policy, :portfolio}, :min_cash_weight, "0.1"),
      number({:policy, :portfolio}, :max_invested_weight, "1.0"),
      number({:portfolio, :current}, :cash_weight, "0.2"),
      number({:portfolio, :current}, :invested_weight, "0.8")
    ]

    Enum.map(facts, fn fact ->
      case Map.get(overrides, {fact.subject, fact.predicate}) do
        nil -> fact
        value -> number_or_fact(fact.subject, fact.predicate, value)
      end
    end)
  end

  defp number_or_fact(subject, predicate, value) when is_number(value) do
    number(subject, predicate, value)
  end

  defp number_or_fact(subject, predicate, value) do
    fact(subject, predicate, value)
  end

  test "deriva elegibilidad y compatibilidad" do
    assert {:ok, result} = Inference.run(base_facts(), DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.subject == {:strategy, "strategy-1"} and fact.predicate == :eligibility and
               fact.object == :eligible
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :compatibility and fact.object == :supported
           end)
  end

  test "deriva regímenes de mercado y compatibilidad más rica" do
    facts =
      base_facts() ++
        [
          fact({:strategy, "strategy-1"}, :primary_asset, "asset-1"),
          number({:strategy, "strategy-1"}, :volatility_tolerance_pct, "3"),
          number({:strategy, "strategy-1"}, :market_volatility_pct, "2"),
          fact({:market, "asset-1"}, :trend, :bullish),
          fact({:market, "asset-1"}, :volatility_regime, :normal)
        ]

    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.subject == {:market, "asset-1"} and fact.predicate == :market_regime and
               fact.object == :risk_on
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.subject == {:strategy, "strategy-1"} and fact.predicate == :regime_fit and
               fact.object == :supported
           end)
  end

  test "advierte incompatibilidad de régimen y tolerancia de volatilidad" do
    facts =
      base_facts() ++
        [
          fact({:strategy, "strategy-1"}, :primary_asset, "asset-1"),
          number({:strategy, "strategy-1"}, :volatility_tolerance_pct, "3"),
          number({:strategy, "strategy-1"}, :market_volatility_pct, "6"),
          fact({:market, "asset-1"}, :trend, :bearish),
          fact({:market, "asset-1"}, :volatility_regime, :extreme)
        ]

    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.subject == {:strategy, "strategy-1"} and fact.predicate == :regime_fit and
               fact.object == :unfavorable
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :warning and fact.object == :market_volatility_above_tolerance
           end)
  end

  test "excluye datos obsoletos con motivo explícito" do
    key = {{:strategy, "strategy-1"}, :data_freshness}
    facts = base_facts(%{key => :stale})
    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :eligibility and fact.object == :excluded
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :exclusion_reason and fact.object == :stale_data
           end)
  end

  test "excluye por drawdown duro" do
    key = {{:strategy, "strategy-1"}, :max_drawdown}
    facts = base_facts(%{key => 70})
    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :exclusion_reason and fact.object == :drawdown_limit
           end)
  end

  test "marca evidencia parcial como indeterminada" do
    key = {{:strategy, "strategy-1"}, :evidence_status}
    facts = base_facts(%{key => :partial})
    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :eligibility and fact.object == :indeterminate
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :indeterminate_reason and fact.object == :partial_evidence
           end)
  end

  test "una estrategia inactiva se excluye, no se ignora" do
    key = {{:strategy, "strategy-1"}, :status}
    facts = base_facts(%{key => :draft})
    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :exclusion_reason and fact.object == :inactive_status
           end)
  end

  test "agrega advertencias sin alterar la elegibilidad" do
    facts =
      base_facts(%{
        {:strategy, "strategy-1"} => :category,
        {:policy, :portfolio} => :warning_strategy_drawdown
      })

    facts =
      Enum.map(facts, fn
        %{subject: {:strategy, "strategy-1"}, predicate: :category} = _fact ->
          fact({:strategy, "strategy-1"}, :category, :trend_following)

        %{subject: {:policy, :portfolio}, predicate: :warning_strategy_drawdown} = _fact ->
          number({:policy, :portfolio}, :warning_strategy_drawdown, "5")

        fact ->
          fact
      end)

    facts =
      Enum.map(facts, fn
        %{subject: {:strategy, "strategy-1"}, predicate: :max_drawdown} ->
          number({:strategy, "strategy-1"}, :max_drawdown, "40")

        fact ->
          fact
      end)

    assert {:ok, result} = Inference.run(facts, DefaultRules.rules())

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :eligibility and fact.object == :eligible
           end)

    assert Enum.any?(result.facts, fn fact ->
             fact.predicate == :warning and fact.object == :high_drawdown
           end)
  end
end
