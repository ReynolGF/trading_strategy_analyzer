defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.KnowledgeBuilder do
  @moduledoc """
  Traduce el snapshot de análisis a hechos tipados.

  Los hechos de mercado, estrategia, portafolio y política son la única entrada
  del motor lógico. El motor no consulta Ecto ni proveedores.

  Es la frontera entre el DSL de estrategias y la inferencia: el AST de
  entrada/salida no se convierte en hechos; su resultado histórico se resume en
  `StrategyProfile` (métricas, régimen, evidencia) y se traduce aquí. El DSL se
  evalúa en Strategies/Backtesting y no duplica las reglas de portafolio.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Fact
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  def build(portfolio, valuation, profiles, market, policy, snapshot) do
    source = %{kind: :snapshot, ref: snapshot.id}
    observed_at = snapshot.as_of

    facts =
      []
      |> add_profile_facts(profiles, market, source, observed_at)
      |> add_market_facts(market, source, observed_at)
      |> add_portfolio_facts(portfolio, valuation, source, observed_at)
      |> add_policy_facts(policy, source, observed_at)

    {:ok, facts}
  end

  defp add_profile_facts(facts, profiles, market, source, observed_at) do
    Enum.reduce(profiles, facts, fn profile, facts ->
      subject = {:strategy, profile.id}
      market_info = Map.get(market, profile.primary_asset_id, %{})

      facts =
        facts
        |> add(subject, :status, strategy_status(profile.status), source, observed_at)
        |> add(subject, :category, profile.category, source, observed_at)
        |> add(subject, :evidence_status, profile.evidence_status, source, observed_at)
        |> add(subject, :data_freshness, profile.data_freshness, source, observed_at)
        |> add(subject, :primary_asset, profile.primary_asset_id, source, observed_at)
        |> add(subject, :market_trend, profile.market_trend, source, observed_at)
        |> add(subject, :market_volatility, profile.market_volatility, source, observed_at)
        |> add_numeric(subject, :max_drawdown, profile.max_drawdown_pct, "%", source, observed_at)
        |> add_numeric(
          subject,
          :annualized_return,
          profile.annualized_return_pct,
          "%",
          source,
          observed_at
        )
        |> add_numeric(subject, :sharpe, profile.sharpe, "ratio", source, observed_at)
        |> add_numeric(subject, :volatility, profile.volatility_pct, "%", source, observed_at)
        |> add_numeric(
          subject,
          :volatility_tolerance_pct,
          profile.volatility_tolerance_pct,
          "%",
          source,
          observed_at
        )
        |> add_numeric(
          subject,
          :market_volatility_pct,
          Map.get(market_info, :realized_volatility_pct),
          "%",
          source,
          observed_at
        )
        |> add_numeric(
          subject,
          :market_rsi,
          Map.get(market_info, :rsi),
          "index",
          source,
          observed_at
        )

      facts =
        Enum.reduce(profile.supported_regimes || [], facts, fn regime, facts ->
          add(facts, subject, :supported_regime, regime, source, observed_at)
        end)

      Enum.reduce(profile.exposures || %{}, facts, fn {asset_id, exposure}, facts ->
        add_numeric(
          facts,
          subject,
          :exposure,
          exposure,
          "fraction",
          source,
          observed_at,
          asset_id
        )
      end)
    end)
  end

  defp add_market_facts(facts, market, source, observed_at) do
    Enum.reduce(market, facts, fn {asset_id, info}, facts ->
      subject = {:market, asset_id}

      facts
      |> add(subject, :trend, info.trend, source, observed_at)
      |> add(subject, :volatility_regime, info.volatility, source, observed_at)
      |> add(subject, :data_freshness, info.freshness, source, observed_at)
      |> add_numeric(
        subject,
        :realized_volatility_pct,
        Map.get(info, :realized_volatility_pct),
        "%",
        source,
        observed_at
      )
      |> add_numeric(subject, :rsi, Map.get(info, :rsi), "index", source, observed_at)
    end)
  end

  defp add_portfolio_facts(facts, portfolio, valuation, source, observed_at) do
    total = valuation.total_value

    cash_weight = fraction(Money.pct(valuation.cash, total))
    invested_weight = fraction(Money.pct(valuation.invested, total))

    facts
    |> add({:portfolio, :current}, :portfolio_id, portfolio.id, source, observed_at)
    |> add({:portfolio, :current}, :base_currency, portfolio.base_currency, source, observed_at)
    |> add_numeric(
      {:portfolio, :current},
      :cash_weight,
      cash_weight,
      "fraction",
      source,
      observed_at
    )
    |> add_numeric(
      {:portfolio, :current},
      :invested_weight,
      invested_weight,
      "fraction",
      source,
      observed_at
    )
    |> add_numeric(
      {:portfolio, :current},
      :total_value,
      total,
      portfolio.base_currency,
      source,
      observed_at
    )
  end

  defp add_policy_facts(facts, policy, source, observed_at) do
    subject = {:policy, :portfolio}

    facts
    |> add_numeric(
      subject,
      :max_strategy_drawdown,
      policy.max_strategy_drawdown_pct,
      "%",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :warning_strategy_drawdown,
      policy.warning_strategy_drawdown_pct,
      "%",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :warning_volatility,
      policy.warning_volatility_pct,
      "%",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :min_cash_weight,
      fraction(policy.min_cash_pct),
      "fraction",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :max_invested_weight,
      fraction(policy.max_invested_pct),
      "fraction",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :max_strategy_weight,
      fraction(policy.max_strategy_weight_pct),
      "fraction",
      source,
      observed_at
    )
    |> add_numeric(
      subject,
      :max_asset_exposure,
      fraction(policy.max_asset_exposure_pct),
      "fraction",
      source,
      observed_at
    )
  end

  defp add(facts, subject, predicate, object, source, observed_at)
       when object not in [nil, :unknown] do
    [
      Fact.new(%{
        subject: subject,
        predicate: predicate,
        object: object,
        source: source,
        observed_at: observed_at,
        snapshot_id: source.ref
      })
      | facts
    ]
  end

  defp add(facts, _subject, _predicate, _object, _source, _observed_at), do: facts

  defp add_numeric(facts, subject, predicate, value, unit, source, observed_at, object \\ nil) do
    with %Decimal{} = value <- numeric(value) do
      [
        Fact.new(%{
          subject: subject,
          predicate: predicate,
          object: object,
          value: value,
          unit: unit,
          source: source,
          observed_at: observed_at,
          snapshot_id: source.ref
        })
        | facts
      ]
    else
      _ -> facts
    end
  end

  defp numeric(nil), do: nil
  defp numeric(%Decimal{} = value), do: value
  defp numeric(value) when is_integer(value), do: Decimal.new(value)
  defp numeric(value) when is_float(value), do: Decimal.from_float(value)

  defp numeric(value) when is_binary(value) do
    case Money.parse(value) do
      {:ok, decimal} -> decimal
      _ -> nil
    end
  end

  defp numeric(_), do: nil

  defp fraction(%Decimal{} = pct), do: Money.div(pct, 100)
  defp fraction(value), do: value |> Money.new() |> Money.div(100)

  defp strategy_status("active"), do: :active
  defp strategy_status("draft"), do: :draft
  defp strategy_status("paused"), do: :paused
  defp strategy_status("archived"), do: :archived
  defp strategy_status(status) when is_atom(status), do: status
  defp strategy_status(_), do: :unknown
end
