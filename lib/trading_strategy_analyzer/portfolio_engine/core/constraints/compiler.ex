defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Compiler do
  @moduledoc """
  Compila perfiles elegibles y política a un `OptimizationProblem` neutral.

  Distingue explícitamente:

  - restricciones duras: presupuesto, límites por estrategia, exposición
    agregada por activo y máximo invertido;
  - preferencias blandas: penalización lineal por advertencias de la
    inferencia (se resta del retorno esperado, con unidades documentadas);
  - advertencias: no alteran la factibilidad.

  No relaja límites duros ni conoce la API de un solver.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Problem
  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.Statistics
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @tolerance 1.0e-9
  @turnover_regularization 1.0e-4

  def compile(_profiles, eligibility, %Policy{} = policy, snapshot, opts \\ []) do
    eligible_entries = Map.get(eligibility, :eligible, [])
    warning_penalty = Money.to_float(policy.warning_penalty_pct) / 100.0
    lambda = Money.to_float(policy.risk_aversion)
    turnover_cost = Money.to_float(policy.transaction_cost_bps) / 10_000.0
    current_weights = Keyword.get(opts, :current_strategy_weights)

    with {:ok, current_weights} <- normalize_current_weights(current_weights) do
      candidates =
        eligible_entries
        |> Enum.map(& &1.profile)
        |> Enum.filter(fn profile ->
          length(profile.return_series || []) >= policy.min_observations
        end)

      insufficient_series =
        eligible_entries
        |> Enum.map(& &1.profile)
        |> Enum.reject(&(&1 in candidates))
        |> Enum.map(fn profile ->
          %{
            profile_id: profile.id,
            name: profile.name,
            status: :excluded,
            reasons: [
              %{
                code: :insufficient_return_series,
                required: policy.min_observations,
                observed: length(profile.return_series || [])
              }
            ]
          }
        end)

      cond do
        candidates == [] ->
          {:error,
           {:no_eligible_candidates,
            %{
              eligible: [],
              excluded: Map.get(eligibility, :excluded, []),
              indeterminate: Map.get(eligibility, :indeterminate, []),
              insufficient_series: insufficient_series
            }}}

        true ->
          case Statistics.align_returns(candidates,
                 min_observations: policy.min_observations,
                 periods_per_year: Keyword.get(opts, :periods_per_year, 252),
                 series_key: :in_sample_return_series
               ) do
            {:ok, returns} ->
              build_problem(
                candidates,
                eligible_entries,
                Map.get(eligibility, :excluded, []),
                Map.get(eligibility, :indeterminate, []),
                returns,
                policy,
                snapshot,
                lambda,
                warning_penalty,
                turnover_cost,
                current_weights,
                insufficient_series
              )

            {:error, reason} ->
              {:error, {:returns_unavailable, reason, insufficient_series}}
          end
      end
    end
  end

  defp build_problem(
         candidates,
         eligible_entries,
         excluded,
         indeterminate,
         returns,
         policy,
         snapshot,
         lambda,
         warning_penalty,
         turnover_cost,
         current_weights,
         insufficient_series
       ) do
    n = length(candidates)
    entry_by_id = Map.new(eligible_entries, &{&1.profile_id, &1})

    max_strategy_weight = min(Money.to_float(policy.max_strategy_weight_pct) / 100.0, 1.0)
    cash_lower = Money.to_float(policy.min_cash_pct) / 100.0
    cash_upper = Money.to_float(policy.max_cash_pct) / 100.0

    turnover_ids = turnover_ids(candidates, current_weights, turnover_cost)
    turnover_count = length(turnover_ids)

    variables =
      Enum.map(candidates, fn profile ->
        %{
          id: profile.id,
          kind: :strategy,
          label: profile.name,
          lower: 0.0,
          upper: max_strategy_weight,
          source: %{strategy_id: profile.id, strategy_version: profile.version}
        }
      end) ++
        [
          %{
            id: :cash,
            kind: :cash,
            label: "Efectivo",
            lower: cash_lower,
            upper: cash_upper,
            source: %{kind: :budget}
          }
        ] ++
        Enum.map(turnover_ids, fn strategy_id ->
          %{
            id: {:turnover, strategy_id},
            kind: :turnover,
            label: "Turnover #{strategy_id}",
            lower: 0.0,
            upper: 1.0,
            source: %{kind: :turnover, strategy_id: strategy_id}
          }
        end)

    soft_scores =
      Enum.map(candidates, fn profile ->
        warning_count =
          entry_by_id
          |> Map.get(profile.id, %{warnings: []})
          |> Map.get(:warnings, [])
          |> length()

        -warning_penalty * warning_count
      end)

    linear =
      (Enum.zip(returns.means, soft_scores) |> Enum.map(fn {mean, soft} -> mean + soft end)) ++
        [0.0] ++ List.duplicate(-turnover_cost, turnover_count)

    quadratic =
      returns.covariance
      |> build_quadratic(lambda, n, turnover_count)
      |> regularize_turnover(n, turnover_count)

    constraints =
      [
        %{
          id: "budget",
          type: :eq,
          coefficients: List.duplicate(1.0, n) ++ [1.0] ++ List.duplicate(0.0, turnover_count),
          rhs: 1.0,
          hard: true,
          source: %{kind: :budget}
        }
      ]
      |> maybe_add_max_invested(n, turnover_count, policy)
      |> add_asset_caps(candidates, n, turnover_count, policy)
      |> add_turnover_constraints(
        candidates,
        current_weights,
        turnover_ids,
        n,
        turnover_count
      )

    problem = %Problem{
      id: "portfolio_optimization:" <> snapshot.id,
      sense: :maximize,
      variables: variables,
      linear: linear,
      quadratic: quadratic,
      constraints: constraints,
      metadata: %{
        snapshot_id: snapshot.id,
        policy: Policy.to_map(policy),
        policy_version: policy.version,
        risk_aversion: lambda,
        warning_penalty_pct: policy.warning_penalty_pct,
        current_strategy_weights: current_weights,
        turnover_cost_bps: policy.transaction_cost_bps,
        turnover_linearized: turnover_count > 0,
        turnover_regularization: if(turnover_count > 0, do: @turnover_regularization, else: nil),
        turnover_variable_ids: Enum.map(turnover_ids, &{:turnover, &1}),
        estimation_window: :in_sample_80_pct,
        out_of_sample:
          Map.new(candidates, fn profile ->
            {profile.id, profile.out_of_sample_metrics || %{}}
          end),
        regime_metrics:
          Map.new(candidates, fn profile ->
            {profile.id, profile.regime_metrics || %{}}
          end),
        formulation: %{
          objective: "max mu^T w - (lambda/2) w^T Sigma w + soft^T w - turnover_cost * sum(t)",
          units: %{
            weights: :fraction,
            expected_returns: :fraction_per_year,
            covariance: :fraction_squared_per_year,
            turnover_cost: :fraction_per_unit_turnover
          },
          expected_return_source: "sample_mean_annualized_in_sample",
          risk_source: "sample_covariance_annualized_in_sample",
          cash_return: 0.0,
          turnover_linearization: "t_i >= |w_i - w_current_i|, t_i >= 0"
        },
        return_metadata: Map.drop(returns, [:ids, :means, :covariance]),
        expected_returns: returns.means,
        covariance: returns.covariance,
        candidates:
          Enum.map(candidates, fn profile ->
            %{
              id: profile.id,
              name: profile.name,
              version: profile.version,
              category: profile.category,
              supported_regimes: profile.supported_regimes,
              evidence_status: profile.evidence_status,
              exposures: profile.exposures,
              warnings: Map.get(entry_by_id, profile.id, %{warnings: []}).warnings,
              provenance: profile.provenance,
              assumptions: profile.assumptions
            }
          end),
        excluded: compact_entries(excluded),
        indeterminate: compact_entries(indeterminate),
        insufficient_series: insufficient_series,
        assumptions: [
          "La media y la covarianza se estiman con el 80 % inicial de la serie; el 20 % final se reserva para diagnóstico fuera de muestra.",
          "La exposición por estrategia es estática por unidad de capital; no modela cambios intraestrategia.",
          "El coste de turnover solo se incluye cuando existe un mapeo actual por estrategia y transaction_cost_bps > 0.",
          "El coste se aplica sobre el L1 de cambios de pesos; no modela impactos de mercado ni costes por activo.",
          "Las variables de turnover llevan una regularización cuadrática mínima para mantener el KKT no singular; su efecto es despreciable y queda registrado."
        ]
      }
    }

    case precheck(problem, policy) do
      :ok ->
        {:ok,
         %{
           problem: problem,
           candidates: candidates,
           returns: returns,
           excluded: excluded,
           indeterminate: indeterminate,
           insufficient_series: insufficient_series,
           warnings: []
         }}

      {:error, reason} ->
        {:error, {:policy_infeasible, reason, problem}}
    end
  end

  defp normalize_current_weights(nil), do: {:ok, nil}

  defp normalize_current_weights(weights) when is_map(weights) and map_size(weights) == 0,
    do: {:ok, nil}

  defp normalize_current_weights(weights) when is_map(weights) do
    result =
      Enum.reduce_while(weights, {:ok, %{}}, fn {strategy_id, value}, {:ok, normalized} ->
        case normalize_weight_fraction(value) do
          {:ok, fraction} ->
            {:cont, {:ok, Map.put(normalized, to_string(strategy_id), fraction)}}

          :error ->
            {:halt, {:error, {:invalid_weight, strategy_id, value}}}
        end
      end)

    with {:ok, normalized} <- result,
         total <- normalized |> Map.values() |> Enum.sum(),
         true <- total <= 1.0 + @tolerance or {:error, {:sum_exceeds_one, total}} do
      {:ok, normalized}
    else
      {:error, reason} -> {:error, {:invalid_current_strategy_weights, reason}}
    end
  end

  defp normalize_current_weights(_), do: {:error, {:invalid_current_strategy_weights, :not_a_map}}

  defp normalize_weight_fraction(%Decimal{} = value),
    do: normalize_weight_float(Money.to_float(value))

  defp normalize_weight_fraction(value) when is_integer(value),
    do: normalize_weight_float(value * 1.0)

  defp normalize_weight_fraction(value) when is_float(value), do: normalize_weight_float(value)

  defp normalize_weight_fraction(value) when is_binary(value) do
    case Money.parse(value) do
      {:ok, decimal} -> normalize_weight_float(Money.to_float(decimal))
      _ -> :error
    end
  end

  defp normalize_weight_fraction(_), do: :error

  defp normalize_weight_float(value) when value >= 0.0 and value <= 1.0, do: {:ok, value}
  defp normalize_weight_float(_), do: :error

  defp turnover_ids(candidates, current_weights, turnover_cost) do
    if is_map(current_weights) and turnover_cost > 0.0 do
      (Enum.map(candidates, & &1.id) ++ Map.keys(current_weights))
      |> Enum.uniq()
      |> Enum.sort()
    else
      []
    end
  end

  defp build_quadratic(covariance, lambda, n, turnover_count) do
    strategy_rows =
      Enum.map(0..(n - 1), fn row ->
        Enum.map(0..(n - 1), fn col ->
          lambda * Enum.at(Enum.at(covariance, row), col)
        end) ++ [0.0] ++ List.duplicate(0.0, turnover_count)
      end)

    cash_row = List.duplicate(0.0, n + 1 + turnover_count)
    turnover_rows = List.duplicate(cash_row, turnover_count)
    strategy_rows ++ [cash_row] ++ turnover_rows
  end

  # La matriz de covarianza no tiene curvatura en efectivo/turnover. Las
  # variables de turnover necesitan una curvatura mínima para que el KKT del
  # solver de referencia no sea singular; el efecto en el objetivo es
  # despreciable y se registra en metadata.
  defp regularize_turnover(quadratic, _n, 0), do: quadratic

  defp regularize_turnover(quadratic, n, turnover_count) do
    first_turnover = n + 1
    last_turnover = first_turnover + turnover_count - 1

    quadratic
    |> Enum.with_index()
    |> Enum.map(fn {row, index} ->
      if index >= first_turnover and index <= last_turnover do
        List.update_at(row, index, &(&1 + @turnover_regularization))
      else
        row
      end
    end)
  end

  defp add_turnover_constraints(
         constraints,
         _candidates,
         _current_weights,
         [],
         _n,
         _turnover_count
       ),
       do: constraints

  defp add_turnover_constraints(
         constraints,
         candidates,
         current_weights,
         turnover_ids,
         n,
         turnover_count
       ) do
    candidate_index =
      candidates |> Enum.with_index() |> Map.new(fn {profile, index} -> {profile.id, index} end)

    variable_count = n + 1 + turnover_count

    turnover_index =
      turnover_ids
      |> Enum.with_index()
      |> Map.new(fn {strategy_id, index} -> {strategy_id, n + 1 + index} end)

    Enum.reduce(turnover_ids, constraints, fn strategy_id, constraints ->
      current = Map.get(current_weights || %{}, strategy_id, 0.0)
      turnover_index = Map.fetch!(turnover_index, strategy_id)

      case Map.fetch(candidate_index, strategy_id) do
        {:ok, strategy_index} ->
          lower =
            List.duplicate(0.0, variable_count)
            |> List.replace_at(strategy_index, -1.0)
            |> List.replace_at(turnover_index, 1.0)

          upper =
            List.duplicate(0.0, variable_count)
            |> List.replace_at(strategy_index, 1.0)
            |> List.replace_at(turnover_index, 1.0)

          constraints ++
            [
              %{
                id: "turnover_lower:" <> to_string(strategy_id),
                type: :ge,
                coefficients: lower,
                rhs: -current,
                hard: true,
                source: %{kind: :turnover, strategy_id: strategy_id, side: :lower}
              },
              %{
                id: "turnover_upper:" <> to_string(strategy_id),
                type: :ge,
                coefficients: upper,
                rhs: current,
                hard: true,
                source: %{kind: :turnover, strategy_id: strategy_id, side: :upper}
              }
            ]

        :error ->
          coefficients =
            List.duplicate(0.0, variable_count)
            |> List.replace_at(turnover_index, 1.0)

          constraints ++
            [
              %{
                id: "turnover_exit:" <> to_string(strategy_id),
                type: :ge,
                coefficients: coefficients,
                rhs: current,
                hard: true,
                source: %{kind: :turnover, strategy_id: strategy_id, side: :exit}
              }
            ]
      end
    end)
  end

  defp maybe_add_max_invested(constraints, n, turnover_count, policy) do
    max_invested = Money.to_float(policy.max_invested_pct) / 100.0

    if max_invested < 1.0 - @tolerance do
      constraints ++
        [
          %{
            id: "max_invested",
            type: :le,
            coefficients: List.duplicate(1.0, n) ++ [0.0] ++ List.duplicate(0.0, turnover_count),
            rhs: max_invested,
            hard: true,
            source: %{kind: :policy, field: :max_invested_pct}
          }
        ]
    else
      constraints
    end
  end

  defp add_asset_caps(constraints, candidates, n, turnover_count, policy) do
    asset_ids =
      candidates
      |> Enum.flat_map(fn profile -> Map.keys(profile.exposures || %{}) end)
      |> Enum.concat(Map.keys(policy.asset_caps || %{}))
      |> Enum.uniq()
      |> Enum.sort()

    Enum.reduce(asset_ids, constraints, fn asset_id, constraints ->
      coefficients =
        Enum.map(candidates, fn profile ->
          profile.exposures
          |> Map.get(asset_id, Decimal.new("0"))
          |> Money.to_float()
        end) ++ [0.0] ++ List.duplicate(0.0, turnover_count)

      _ = n
      cap = Policy.asset_cap(policy, asset_id)
      cap_fraction = Money.to_float(cap) / 100.0

      if cap_fraction < 1.0 - @tolerance and Enum.any?(coefficients, &(&1 > @tolerance)) do
        constraints ++
          [
            %{
              id: "asset_cap:" <> to_string(asset_id),
              type: :le,
              coefficients: coefficients,
              rhs: cap_fraction,
              hard: true,
              source: %{kind: :asset_cap, asset_id: asset_id, cap_pct: cap}
            }
          ]
      else
        constraints
      end
    end)
  end

  defp precheck(problem, policy) do
    strategy_variables = Problem.strategy_variables(problem)
    cash_variable = Problem.cash_variable(problem)

    lower_sum = Enum.reduce(strategy_variables, 0.0, &(&1.lower + &2))
    upper_sum = Enum.reduce(strategy_variables, 0.0, &(&1.upper + &2))

    cash_lower = if cash_variable, do: cash_variable.lower, else: 0.0
    cash_upper = if cash_variable, do: cash_variable.upper, else: 0.0

    max_invested = Money.to_float(policy.max_invested_pct) / 100.0

    cond do
      lower_sum + cash_lower > 1.0 + @tolerance ->
        {:error, %{kind: :budget_lower_bound, lower_sum: lower_sum, cash_lower: cash_lower}}

      upper_sum + cash_upper < 1.0 - @tolerance ->
        {:error, %{kind: :budget_upper_bound, upper_sum: upper_sum, cash_upper: cash_upper}}

      lower_sum > max_invested + @tolerance ->
        {:error,
         %{
           kind: :max_invested_below_lower_bounds,
           lower_sum: lower_sum,
           max_invested: max_invested
         }}

      true ->
        check_asset_caps(problem)
    end
  end

  defp compact_entries(entries) do
    Enum.map(entries, fn entry ->
      %{
        profile_id: entry.profile_id,
        name: entry.name,
        status: entry.status,
        reasons: entry.reasons,
        warnings: entry.warnings
      }
    end)
  end

  defp check_asset_caps(problem) do
    strategy_variables = Problem.strategy_variables(problem)

    result =
      Enum.find_value(problem.constraints, fn constraint ->
        if String.starts_with?(to_string(constraint.id), "asset_cap:") do
          minimum =
            constraint.coefficients
            |> Enum.take(length(strategy_variables))
            |> Enum.zip(strategy_variables)
            |> Enum.reduce(0.0, fn {coefficient, variable}, acc ->
              acc + coefficient * variable.lower
            end)

          if minimum > constraint.rhs + @tolerance do
            {:error,
             %{
               kind: :asset_cap_below_lower_bounds,
               constraint: constraint.id,
               minimum: minimum,
               cap: constraint.rhs
             }}
          end
        end
      end)

    result || :ok
  end
end
