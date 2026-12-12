defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Inference do
  @moduledoc """
  Motor puro de encadenamiento hacia adelante.

  - Parte de hechos iniciales inmutables.
  - Evalúa reglas declarativas sobre el snapshot actual.
  - Deriva hechos con procedencia y evidencias.
  - Deduplica por identidad semántica.
  - Itera hasta punto fijo o hasta un límite explícito.
  - Evalúa las reglas por `priority` descendente; el orden declarado se conserva
    dentro de la misma prioridad.
  - Conserva conflictos y condiciones desconocidas en el resultado.

  No ejecuta strings ni código del usuario. La negación por ausencia solo se
  evalúa sobre predicados declarados cerrados; en otro caso devuelve
  `:unknown`.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Fact
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Inference.Result
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Rule

  @functional_predicates [
    :eligibility,
    :market_trend,
    :market_volatility,
    :market_regime,
    :regime_fit,
    :data_freshness,
    :evidence_status,
    :compatibility
  ]

  @defaults %{
    max_iterations: 50,
    max_facts: 5_000,
    max_rule_firings: 10_000,
    max_bindings: 5_000,
    closed_predicates: [],
    functional_predicates: @functional_predicates,
    trace_all: false,
    trace_limit: 2_000
  }

  @doc """
  Ejecuta una corrida de inferencia.

  Devuelve `{:ok, %Result{}}` cuando la ejecución termina (incluido el caso
  `:limit_reached`) y `{:error, reason}` cuando las reglas o los hechos son
  inválidos.
  """
  def run(initial_facts, rules, opts \\ []) do
    opts = normalize_options(opts)

    rules =
      rules
      |> Enum.map(&normalize_rule/1)
      |> sort_rules_by_priority()

    with :ok <- validate_rules(rules),
         {:ok, initial_facts} <- normalize_initial_facts(initial_facts, opts) do
      state = initial_state(initial_facts, rules, opts)
      state = detect_initial_conflicts(state)

      state =
        if state.limit do
          state
        else
          loop(state, rules, opts)
        end

      {:ok, build_result(state, initial_facts)}
    end
  end

  @doc "Explica un hecho derivado recorriendo reglas y evidencias."
  def explain(%Result{} = result, fact_or_id) do
    facts_by_id = Map.new(result.facts, &{&1.id, &1})

    fact =
      case fact_or_id do
        %Fact{} = fact -> facts_by_id[fact.id]
        id when is_binary(id) -> facts_by_id[id]
        key -> Enum.find(result.facts, &(Fact.key(&1) == key))
      end

    case fact do
      nil -> {:error, :fact_not_found}
      fact -> {:ok, explain_fact(fact, result, facts_by_id, MapSet.new())}
    end
  end

  @doc "Devuelve el hecho más reciente para una clave semántica."
  def find_fact(%Result{} = result, key) do
    Enum.find(result.facts, &(Fact.key(&1) == key))
  end

  defp loop(state, rules, opts) do
    cond do
      state.limit != nil ->
        %{state | status: :limit_reached}

      state.iterations >= opts.max_iterations ->
        %{state | status: :limit_reached, limit: :max_iterations}

      true ->
        {state, new_count} =
          Enum.reduce(rules, {state, 0}, fn rule, {state, new_count} ->
            if rule.enabled do
              {state, count} = apply_rule(rule, state, opts)
              {state, new_count + count}
            else
              {state, new_count}
            end
          end)

        state = %{state | iterations: state.iterations + 1}

        cond do
          state.limit != nil ->
            %{state | status: :limit_reached}

          new_count == 0 ->
            %{state | status: :complete}

          length(state.facts) >= opts.max_facts ->
            %{state | status: :limit_reached, limit: :max_facts}

          true ->
            loop(state, rules, opts)
        end
    end
  end

  defp apply_rule(rule, state, opts) do
    case evaluate_condition(rule.conditions, state, opts, %{}, []) do
      {:ok, matches} ->
        matches
        |> Enum.uniq_by(fn match -> {match.bindings, match.support} end)
        |> Enum.reduce({state, 0}, fn match, {state, new_count} ->
          if state.limit || state.firing_count >= opts.max_rule_firings do
            {%{state | limit: state.limit || :max_rule_firings}, new_count}
          else
            {state, count} = apply_match(rule, match, state, opts)
            {state, new_count + count}
          end
        end)

      {:unknown, reasons} ->
        state =
          if opts.trace_all or reasons != [] do
            add_unknown(state, rule, reasons)
          else
            state
          end

        {state, 0}
    end
  end

  defp apply_match(rule, match, state, opts) do
    conclusions =
      Enum.map(rule.conclusions, fn conclusion ->
        instantiate_conclusion(rule, conclusion, match, state, opts)
      end)

    {valid, errors} = Enum.split_with(conclusions, &match?({:ok, _}, &1))

    state =
      Enum.reduce(errors, state, fn {:error, reason}, state ->
        %{state | errors: [%{rule_id: rule.id, reason: reason} | state.errors]}
      end)

    {state, new_facts} =
      Enum.reduce(valid, {state, []}, fn {:ok, fact}, {state, new_facts} ->
        case add_fact(state, fact) do
          {:new, state} -> {state, [fact | new_facts]}
          {:duplicate, state} -> {state, new_facts}
          {:limit, state} -> {state, new_facts}
        end
      end)

    state =
      if new_facts == [] do
        state
      else
        %{
          state
          | firing_count: state.firing_count + 1,
            fired_rules: Enum.uniq([rule.id | state.fired_rules]),
            trace:
              [
                %{
                  iteration: state.iterations,
                  rule_id: rule.id,
                  rule_version: rule.version,
                  status: :fired,
                  bindings: sanitize_bindings(match.bindings),
                  support: Enum.sort(match.support),
                  conclusions: new_facts |> Enum.map(& &1.id) |> Enum.sort(),
                  reasons: []
                }
                | state.trace
              ]
              |> Enum.take(opts.trace_limit)
        }
      end

    {state, length(new_facts)}
  end

  defp instantiate_conclusion(rule, conclusion, match, state, opts) do
    case conclusion do
      {:assert, subject, predicate, object} ->
        instantiate_conclusion(
          rule,
          {:assert, subject, predicate, object, %{}},
          match,
          state,
          opts
        )

      {:assert, subject, predicate, object, options} ->
        with {:ok, subject} <- resolve_template(subject, match.bindings),
             {:ok, predicate} <- resolve_template(predicate, match.bindings),
             {:ok, object} <- resolve_optional_template(object, match.bindings),
             {:ok, value} <- resolve_optional_template(Map.get(options, :value), match.bindings),
             true <- not is_nil(subject) or {:error, :missing_subject},
             true <- not is_nil(predicate) or {:error, :missing_predicate} do
          Fact.new(%{
            subject: subject,
            predicate: predicate,
            object: object,
            value: value,
            unit: Map.get(options, :unit),
            confidence: Map.get(options, :confidence),
            source: %{
              kind: :rule,
              rule_id: rule.id,
              rule_version: rule.version,
              description: rule.description
            },
            evidence_ids: Enum.sort(match.support),
            observed_at: Map.get(opts, :now, DateTime.utc_now()),
            valid_until: Map.get(options, :valid_until),
            snapshot_id: Map.get(opts, :snapshot_id),
            rule_id: rule.id,
            rule_version: rule.version,
            step: state.iterations,
            metadata: Map.get(options, :metadata) || %{}
          })
          |> then(&{:ok, &1})
        end

      _ ->
        {:error, {:invalid_conclusion, conclusion}}
    end
  end

  defp evaluate_condition({:all, conditions}, state, opts, bindings, support) do
    evaluate_all(
      conditions,
      state,
      opts,
      [%{bindings: bindings, support: support}],
      opts.max_bindings
    )
  end

  defp evaluate_condition({:any, conditions}, state, opts, bindings, support) do
    evaluate_any(conditions, state, opts, bindings, support)
  end

  defp evaluate_condition({:not, condition}, state, opts, bindings, support) do
    case evaluate_condition(condition, state, opts, bindings, support) do
      {:ok, []} ->
        {:ok, [%{bindings: bindings, support: support}]}

      {:ok, matches} ->
        introduced = Map.keys(List.first(matches).bindings) -- Map.keys(bindings)

        if introduced == [] do
          {:ok, []}
        else
          {:unknown, [{:negation_with_bindings, introduced}]}
        end

      {:unknown, reasons} ->
        {:unknown, reasons}
    end
  end

  defp evaluate_condition({:fact, subject, predicate, object}, state, opts, bindings, support) do
    match_facts(state, subject, predicate, object, :object, opts, bindings, support)
  end

  defp evaluate_condition(
         {:fact_value, subject, predicate, value},
         state,
         opts,
         bindings,
         support
       ) do
    match_facts(state, subject, predicate, value, :value, opts, bindings, support)
  end

  defp evaluate_condition({:not_fact, subject, predicate, object}, state, opts, bindings, support) do
    predicate_name = resolve_predicate_name(predicate, bindings)

    if closed_predicate?(predicate_name, opts) do
      case match_facts(state, subject, predicate, object, :object, opts, bindings, support) do
        {:ok, []} -> {:ok, [%{bindings: bindings, support: support}]}
        {:ok, _matches} -> {:ok, []}
        {:unknown, reasons} -> {:unknown, reasons}
      end
    else
      {:unknown, [{:open_predicate_negation, predicate_name}]}
    end
  end

  defp evaluate_condition({:compare, left, operator, right}, _state, _opts, bindings, support) do
    with {:ok, left_value} <- resolve_operand(left, bindings),
         {:ok, right_value} <- resolve_operand(right, bindings) do
      case compare_values(left_value, right_value, operator) do
        true -> {:ok, [%{bindings: bindings, support: support}]}
        false -> {:ok, []}
        :unknown -> {:unknown, [{:uncomparable_values, operator}]}
      end
    else
      _ -> {:unknown, [{:unbound_operand, left, right}]}
    end
  end

  defp evaluate_condition({:in, value, values}, _state, _opts, bindings, support) do
    with {:ok, resolved} <- resolve_operand(value, bindings) do
      if Enum.any?(values, &equivalent?(resolved, &1)) do
        {:ok, [%{bindings: bindings, support: support}]}
      else
        {:ok, []}
      end
    else
      _ -> {:unknown, [{:unbound_operand, value}]}
    end
  end

  defp evaluate_condition(condition, _state, _opts, _bindings, _support) do
    {:unknown, [{:unsupported_condition, condition}]}
  end

  defp evaluate_all([], _state, _opts, matches, _limit), do: {:ok, matches}

  defp evaluate_all([condition | rest], state, opts, matches, limit) do
    results =
      Enum.reduce_while(matches, {:ok, []}, fn match, {:ok, accumulated} ->
        case evaluate_condition(condition, state, opts, match.bindings, match.support) do
          {:ok, new_matches} ->
            combined = accumulated ++ new_matches

            if length(combined) > limit do
              {:halt, {:unknown, [{:max_bindings_exceeded, limit}]}}
            else
              {:cont, {:ok, combined}}
            end

          {:unknown, reasons} ->
            {:halt, {:unknown, reasons}}
        end
      end)

    case results do
      {:ok, []} -> {:ok, []}
      {:ok, new_matches} -> evaluate_all(rest, state, opts, new_matches, limit)
      {:unknown, reasons} -> {:unknown, reasons}
    end
  end

  defp evaluate_any(conditions, state, opts, bindings, support) do
    {matches, unknowns} =
      Enum.reduce(conditions, {[], []}, fn condition, {matches, unknowns} ->
        case evaluate_condition(condition, state, opts, bindings, support) do
          {:ok, new_matches} -> {matches ++ new_matches, unknowns}
          {:unknown, reasons} -> {matches, unknowns ++ reasons}
        end
      end)

    cond do
      matches != [] -> {:ok, matches}
      unknowns != [] -> {:unknown, unknowns}
      true -> {:ok, []}
    end
  end

  defp match_facts(state, subject, predicate, object, target, opts, bindings, support) do
    facts =
      case predicate do
        {:var, _name} -> state.facts
        _ -> Map.get(state.by_predicate, predicate, [])
      end

    matches =
      facts
      |> Enum.reduce([], fn fact, matches ->
        with {:ok, bindings} <- unify_pattern(subject, fact.subject, bindings),
             {:ok, bindings} <- unify_pattern(predicate, fact.predicate, bindings),
             {:ok, bindings} <- unify_pattern(object, fact_field(fact, target), bindings) do
          [%{bindings: bindings, support: Enum.uniq([fact.id | support])} | matches]
        else
          _ -> matches
        end
      end)
      |> Enum.reverse()

    if length(matches) > opts.max_bindings do
      {:unknown, [{:max_bindings_exceeded, opts.max_bindings}]}
    else
      {:ok, matches}
    end
  end

  defp fact_field(fact, :object), do: fact.object
  defp fact_field(fact, :value), do: fact.value

  defp resolve_predicate_name({:var, _name}, _bindings), do: nil
  defp resolve_predicate_name(predicate, _bindings), do: predicate

  defp closed_predicate?(nil, _opts), do: false
  defp closed_predicate?(predicate, opts), do: MapSet.member?(opts.closed_predicates, predicate)

  defp unify_pattern(:any, _value, bindings), do: {:ok, bindings}

  defp unify_pattern({:var, name}, value, bindings) do
    case Map.fetch(bindings, name) do
      {:ok, bound} ->
        if equivalent?(bound, value), do: {:ok, bindings}, else: :error

      :error ->
        {:ok, Map.put(bindings, name, value)}
    end
  end

  defp unify_pattern(pattern, value, bindings) when is_tuple(pattern) and is_tuple(value) do
    if tuple_size(pattern) == tuple_size(value) do
      pattern
      |> Tuple.to_list()
      |> Enum.zip(Tuple.to_list(value))
      |> Enum.reduce_while({:ok, bindings}, fn {pattern_item, value_item}, {:ok, bindings} ->
        case unify_pattern(pattern_item, value_item, bindings) do
          {:ok, bindings} -> {:cont, {:ok, bindings}}
          :error -> {:halt, :error}
        end
      end)
    else
      :error
    end
  end

  defp unify_pattern(%Decimal{} = pattern, value, bindings) do
    if equivalent?(pattern, value), do: {:ok, bindings}, else: :error
  end

  defp unify_pattern(pattern, value, bindings) do
    if equivalent?(pattern, value), do: {:ok, bindings}, else: :error
  end

  defp resolve_template({:var, name}, bindings), do: Map.fetch(bindings, name)
  defp resolve_template(:any, _bindings), do: {:error, :wildcard_in_conclusion}

  defp resolve_template(template, bindings) when is_tuple(template) do
    template
    |> Tuple.to_list()
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, resolved} ->
      case resolve_template(item, bindings) do
        {:ok, value} -> {:cont, {:ok, [value | resolved]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, resolved} -> {:ok, resolved |> Enum.reverse() |> List.to_tuple()}
      error -> error
    end
  end

  defp resolve_template(value, _bindings), do: {:ok, value}

  defp resolve_optional_template(nil, _bindings), do: {:ok, nil}
  defp resolve_optional_template(template, bindings), do: resolve_template(template, bindings)

  defp resolve_operand({:var, name}, bindings), do: Map.fetch(bindings, name)
  defp resolve_operand(value, _bindings), do: {:ok, value}

  defp compare_values(left, right, :eq), do: equivalent?(left, right)
  defp compare_values(left, right, :neq), do: not equivalent?(left, right)

  defp compare_values(left, right, operator) when operator in [:gt, :gte, :lt, :lte] do
    with {:ok, left} <- to_decimal(left),
         {:ok, right} <- to_decimal(right) do
      comparison = Decimal.compare(left, right)

      case operator do
        :gt -> comparison == :gt
        :gte -> comparison in [:gt, :eq]
        :lt -> comparison == :lt
        :lte -> comparison in [:lt, :eq]
      end
    else
      _ -> :unknown
    end
  end

  defp equivalent?(nil, nil), do: true
  defp equivalent?(nil, _), do: false
  defp equivalent?(_, nil), do: false

  defp equivalent?(left, right)
       when is_number(left) or is_number(right) or is_binary(left) or
              is_binary(right) or is_struct(left, Decimal) or
              is_struct(right, Decimal) do
    case {to_decimal(left), to_decimal(right)} do
      {{:ok, left}, {:ok, right}} -> Decimal.compare(left, right) == :eq
      _ -> left == right
    end
  end

  defp equivalent?(left, right), do: left == right

  defp to_decimal(%Decimal{} = value), do: {:ok, value}
  defp to_decimal(value) when is_integer(value), do: {:ok, Decimal.new(value)}
  defp to_decimal(value) when is_float(value), do: {:ok, Decimal.from_float(value)}

  defp to_decimal(value) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> {:ok, decimal}
      _ -> :error
    end
  end

  defp to_decimal(_), do: :error

  defp add_fact(state, fact) do
    key = Fact.key(fact)

    cond do
      MapSet.member?(state.keys, key) ->
        {:duplicate, state}

      state.fact_count >= state.options.max_facts ->
        {:limit, %{state | limit: :max_facts}}

      true ->
        conflicts = detect_conflicts(fact, state)

        state = %{
          state
          | facts: [fact | state.facts],
            by_id: Map.put(state.by_id, fact.id, fact),
            by_predicate: Map.update(state.by_predicate, fact.predicate, [fact], &[fact | &1]),
            keys: MapSet.put(state.keys, key),
            fact_count: state.fact_count + 1,
            conflicts: state.conflicts ++ conflicts
        }

        {:new, state}
    end
  end

  defp detect_conflicts(fact, state) do
    if MapSet.member?(state.functional_predicates, fact.predicate) do
      state.by_predicate
      |> Map.get(fact.predicate, [])
      |> Enum.filter(&(&1.subject == fact.subject))
      |> Enum.flat_map(fn existing ->
        if Fact.key(existing) == Fact.key(fact) do
          []
        else
          [
            %{
              subject: fact.subject,
              predicate: fact.predicate,
              existing_id: existing.id,
              incoming_id: fact.id,
              existing: Fact.to_map(existing),
              incoming: Fact.to_map(fact),
              rule_id: fact.rule_id,
              rule_version: fact.rule_version
            }
          ]
        end
      end)
    else
      []
    end
  end

  defp detect_initial_conflicts(state) do
    {conflicts, _seen} =
      Enum.reduce(state.facts, {[], %{}}, fn fact, {conflicts, seen} ->
        functional? = MapSet.member?(state.functional_predicates, fact.predicate)
        group = {fact.subject, fact.predicate}

        previous =
          if functional? do
            Map.get(seen, group, [])
          else
            []
          end

        new_conflicts =
          Enum.flat_map(previous, fn existing ->
            if Fact.key(existing) == Fact.key(fact) do
              []
            else
              [
                %{
                  subject: fact.subject,
                  predicate: fact.predicate,
                  existing_id: existing.id,
                  incoming_id: fact.id,
                  existing: Fact.to_map(existing),
                  incoming: Fact.to_map(fact),
                  rule_id: nil,
                  rule_version: nil
                }
              ]
            end
          end)

        {conflicts ++ new_conflicts, Map.put(seen, group, [fact | previous])}
      end)

    %{state | conflicts: state.conflicts ++ conflicts}
  end

  defp add_unknown(state, rule, reasons) do
    entry = %{
      rule_id: rule.id,
      rule_version: rule.version,
      reasons: reasons,
      iteration: state.iterations
    }

    key = {rule.id, reasons}

    if MapSet.member?(state.unknown_keys, key) do
      state
    else
      %{
        state
        | unknown: [entry | state.unknown],
          unknown_keys: MapSet.put(state.unknown_keys, key)
      }
    end
  end

  defp build_result(state, initial_facts) do
    facts = Enum.sort_by(state.facts, &Fact.key/1)
    initial_keys = MapSet.new(initial_facts, &Fact.key/1)

    derived_facts =
      facts
      |> Enum.reject(&MapSet.member?(initial_keys, Fact.key(&1)))
      |> Enum.sort_by(&Fact.key/1)

    %Result{
      facts: facts,
      initial_facts: Enum.sort_by(initial_facts, &Fact.key/1),
      derived_facts: derived_facts,
      trace: Enum.reverse(state.trace),
      unknown: Enum.reverse(state.unknown),
      conflicts: state.conflicts,
      fired_rules: Enum.sort(state.fired_rules),
      iterations: state.iterations,
      status: state.status,
      limit: state.limit,
      rules: Map.new(state.rules, fn rule -> {rule.id, rule} end),
      options: sanitize_options(state.options),
      errors: Enum.reverse(state.errors)
    }
  end

  defp explain_fact(fact, result, facts_by_id, visited) do
    if MapSet.member?(visited, fact.id) do
      %{fact: Fact.to_map(fact), cycle: true, evidence: []}
    else
      visited = MapSet.put(visited, fact.id)
      rule = result.rules[fact.rule_id]

      evidence =
        fact.evidence_ids
        |> Enum.map(&Map.get(facts_by_id, &1))
        |> Enum.reject(&is_nil/1)
        |> Enum.map(&explain_fact(&1, result, facts_by_id, visited))

      %{
        fact: Fact.to_map(fact),
        rule:
          rule &&
            %{
              id: rule.id,
              version: rule.version,
              description: rule.description
            },
        evidence: evidence
      }
    end
  end

  defp validate_rules(rules) do
    errors =
      rules
      |> Enum.map(fn rule ->
        case Rule.validate(rule) do
          :ok -> nil
          {:error, reason} -> {rule.id, reason}
        end
      end)
      |> Enum.reject(&is_nil/1)

    if errors == [], do: :ok, else: {:error, {:invalid_rules, errors}}
  end

  defp normalize_rule(%Rule{} = rule), do: rule
  defp normalize_rule(attrs) when is_map(attrs), do: Rule.new(attrs)
  defp normalize_rule(other), do: other

  defp sort_rules_by_priority(rules) do
    rules
    |> Enum.with_index()
    |> Enum.sort_by(fn {rule, index} -> {-rule_priority(rule), index} end)
    |> Enum.map(fn {rule, _index} -> rule end)
  end

  defp rule_priority(%Rule{priority: priority}) when is_integer(priority), do: priority
  defp rule_priority(_rule), do: 0

  defp normalize_initial_facts(facts, opts) when is_list(facts) do
    facts =
      Enum.map(facts, fn
        %Fact{} = fact -> fact
        attrs when is_map(attrs) -> Fact.new(attrs)
        other -> other
      end)

    invalid =
      Enum.reject(facts, fn
        %Fact{} = fact -> not is_nil(fact.subject) and not is_nil(fact.predicate)
        _ -> false
      end)

    cond do
      invalid != [] ->
        {:error, {:invalid_facts, invalid}}

      true ->
        facts =
          facts
          |> Enum.map(fn fact ->
            %{
              fact
              | snapshot_id: fact.snapshot_id || Map.get(opts, :snapshot_id),
                observed_at: fact.observed_at || Map.get(opts, :now, DateTime.utc_now())
            }
          end)
          |> deduplicate_initial()

        {:ok, facts}
    end
  end

  defp normalize_initial_facts(_facts, _opts), do: {:error, :facts_must_be_list}

  defp deduplicate_initial(facts) do
    {deduped, _keys} =
      Enum.reduce(facts, {[], MapSet.new()}, fn fact, {acc, keys} ->
        key = Fact.key(fact)

        if MapSet.member?(keys, key) do
          {acc, keys}
        else
          {[fact | acc], MapSet.put(keys, key)}
        end
      end)

    Enum.reverse(deduped)
  end

  defp initial_state(initial_facts, rules, opts) do
    by_id = Map.new(initial_facts, &{&1.id, &1})
    by_predicate = Enum.group_by(initial_facts, & &1.predicate)

    %{
      facts: Enum.reverse(initial_facts),
      by_id: by_id,
      by_predicate: by_predicate,
      keys: MapSet.new(initial_facts, &Fact.key/1),
      trace: [],
      unknown: [],
      unknown_keys: MapSet.new(),
      conflicts: [],
      fired_rules: [],
      iterations: 0,
      status: :complete,
      limit: nil,
      fact_count: length(initial_facts),
      firing_count: 0,
      rules: rules,
      options: opts,
      functional_predicates: MapSet.new(opts.functional_predicates),
      errors: []
    }
  end

  defp normalize_options(opts) when is_list(opts), do: normalize_options(Map.new(opts))

  defp normalize_options(opts) when is_map(opts) do
    opts = Map.merge(@defaults, opts)

    opts
    |> Map.put(:closed_predicates, MapSet.new(Map.get(opts, :closed_predicates, [])))
    |> Map.put(:functional_predicates, MapSet.new(Map.get(opts, :functional_predicates, [])))
    |> Map.put(:now, Map.get(opts, :now) || DateTime.utc_now())
  end

  defp sanitize_bindings(bindings) do
    Map.new(bindings, fn {key, value} -> {key, sanitize_value(value)} end)
  end

  defp sanitize_value(%Decimal{} = value), do: Decimal.to_string(value)
  defp sanitize_value(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp sanitize_value(value) when is_atom(value), do: Atom.to_string(value)
  defp sanitize_value(value) when is_list(value), do: Enum.map(value, &sanitize_value/1)

  defp sanitize_value(value) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, val} -> {key, sanitize_value(val)} end)

  defp sanitize_value(value), do: value

  defp sanitize_options(opts) do
    Map.new(opts, fn {key, value} -> {key, sanitize_value(value)} end)
    |> Map.drop([:now])
  end
end
