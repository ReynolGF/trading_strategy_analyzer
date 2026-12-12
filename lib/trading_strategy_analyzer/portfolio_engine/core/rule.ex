defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Rule do
  @moduledoc """
  Regla declarativa segura.

  Las condiciones son estructuras de datos, nunca strings ni código. El
  intérprete solo entiende los operadores enumerados en este módulo.

  Formas de condición soportadas:

      {:fact, subject, predicate, object}
      {:fact_value, subject, predicate, value}
      {:not_fact, subject, predicate, object}
      {:compare, left, operator, right}
      {:in, value, values}
      {:all, conditions}
      {:any, conditions}
      {:not, condition}

  Los patrones admiten `:any` y `{:var, name}`. Las conclusiones son:

      {:assert, subject, predicate, object}
      {:assert, subject, predicate, object, options}

  `priority` ordena la evaluación de reglas dentro de cada iteración: un valor
  mayor se evalúa antes. No es un valor de verdad ni resuelve conflictos por sí
  solo; los conflictos funcionales se conservan y se reportan en el resultado.
  """

  @enforce_keys [:id, :conditions, :conclusions]
  defstruct id: nil,
            version: 1,
            description: nil,
            conditions: nil,
            conclusions: [],
            enabled: true,
            priority: 0,
            source: nil,
            metadata: %{}

  @type t :: %__MODULE__{
          id: atom() | String.t(),
          version: term(),
          description: String.t() | nil,
          conditions: term(),
          conclusions: [term()],
          enabled: boolean(),
          priority: integer(),
          source: term(),
          metadata: map()
        }

  @max_depth 16
  @max_conditions 80
  @comparison_operators [:eq, :neq, :gt, :gte, :lt, :lte]

  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      id: Map.get(attrs, :id) || Map.get(attrs, "id"),
      version: Map.get(attrs, :version) || Map.get(attrs, "version") || 1,
      description: Map.get(attrs, :description) || Map.get(attrs, "description"),
      conditions: Map.get(attrs, :conditions) || Map.get(attrs, "conditions"),
      conclusions: Map.get(attrs, :conclusions) || Map.get(attrs, "conclusions") || [],
      enabled: Map.get(attrs, :enabled, Map.get(attrs, "enabled", true)),
      priority: Map.get(attrs, :priority) || Map.get(attrs, "priority") || 0,
      source: Map.get(attrs, :source) || Map.get(attrs, "source"),
      metadata: Map.get(attrs, :metadata) || Map.get(attrs, "metadata") || %{}
    }
  end

  @doc "Valida estructura y profundidad de una regla."
  def validate(%__MODULE__{} = rule) do
    with :ok <- validate_id(rule.id),
         :ok <- validate_priority(rule.priority),
         :ok <- validate_conclusion_list(rule.conclusions),
         :ok <- validate_condition(rule.conditions, 0, 0),
         :ok <- validate_conclusions(rule.conclusions) do
      :ok
    end
  end

  def validate(_), do: {:error, :not_a_rule}

  defp validate_conclusion_list([]), do: {:error, :missing_conclusions}
  defp validate_conclusion_list(conclusions) when is_list(conclusions), do: :ok
  defp validate_conclusion_list(_), do: {:error, :conclusions_must_be_list}

  def comparison_operators, do: @comparison_operators

  defp validate_id(nil), do: {:error, :missing_id}
  defp validate_id(id) when is_atom(id) or is_binary(id), do: :ok
  defp validate_id(_), do: {:error, :invalid_id}

  defp validate_priority(priority) when is_integer(priority), do: :ok
  defp validate_priority(priority), do: {:error, {:invalid_priority, priority}}

  defp validate_condition(_condition, depth, _count) when depth > @max_depth,
    do: {:error, :max_depth_exceeded}

  defp validate_condition(_condition, _depth, count) when count > @max_conditions,
    do: {:error, :too_many_conditions}

  defp validate_condition({:fact, subject, predicate, object}, depth, count) do
    with :ok <- validate_predicate(predicate),
         :ok <- validate_pattern(subject),
         :ok <- validate_pattern(object) do
      _ = depth
      _ = count
      :ok
    end
  end

  defp validate_condition({:fact_value, subject, predicate, value}, depth, count) do
    with :ok <- validate_predicate(predicate),
         :ok <- validate_pattern(subject),
         :ok <- validate_pattern(value) do
      _ = depth
      _ = count
      :ok
    end
  end

  defp validate_condition({:not_fact, subject, predicate, object}, depth, count) do
    validate_condition({:fact, subject, predicate, object}, depth, count)
  end

  defp validate_condition({:compare, left, operator, right}, _depth, _count) do
    with true <- operator in @comparison_operators or {:error, {:invalid_operator, operator}},
         :ok <- validate_operand(left),
         :ok <- validate_operand(right) do
      :ok
    end
  end

  defp validate_condition({:in, value, values}, _depth, _count) do
    with :ok <- validate_operand(value),
         true <- is_list(values) or {:error, :invalid_in_values} do
      :ok
    end
  end

  defp validate_condition({:all, conditions}, depth, count) when is_list(conditions) do
    validate_children(conditions, depth + 1, count)
  end

  defp validate_condition({:any, conditions}, depth, count) when is_list(conditions) do
    validate_children(conditions, depth + 1, count)
  end

  defp validate_condition({:not, condition}, depth, count) do
    validate_condition(condition, depth + 1, count + 1)
  end

  defp validate_condition(other, _depth, _count), do: {:error, {:invalid_condition, other}}

  defp validate_children(conditions, depth, count) do
    conditions
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {condition, index}, :ok ->
      case validate_condition(condition, depth, count + index + 1) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {index, reason}}}
      end
    end)
  end

  defp validate_predicate(nil), do: {:error, :missing_predicate}
  defp validate_predicate(predicate) when is_atom(predicate), do: :ok
  defp validate_predicate({:var, name}) when is_atom(name), do: :ok
  defp validate_predicate(predicate), do: {:error, {:invalid_predicate, predicate}}

  defp validate_operand({:var, name}) when is_atom(name), do: :ok

  defp validate_operand(value) when is_number(value) or is_binary(value) or is_atom(value),
    do: :ok

  defp validate_operand(value), do: {:error, {:invalid_operand, value}}

  defp validate_pattern(:any), do: :ok
  defp validate_pattern({:var, name}) when is_atom(name), do: :ok

  defp validate_pattern(tuple) when is_tuple(tuple) do
    tuple
    |> Tuple.to_list()
    |> Enum.reduce_while(:ok, fn pattern, :ok ->
      case validate_pattern(pattern) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp validate_pattern(value) when is_atom(value) or is_binary(value) or is_number(value),
    do: :ok

  defp validate_pattern(%Decimal{}), do: :ok
  defp validate_pattern(value), do: {:error, {:invalid_pattern, value}}

  defp validate_conclusions(conclusions) do
    conclusions
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {conclusion, index}, :ok ->
      case validate_conclusion(conclusion) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {index, reason}}}
      end
    end)
  end

  defp validate_conclusion({:assert, subject, predicate, object}) do
    validate_conclusion({:assert, subject, predicate, object, %{}})
  end

  defp validate_conclusion({:assert, subject, predicate, object, options}) do
    with :ok <- validate_conclusion_predicate(predicate),
         :ok <- validate_pattern(subject),
         :ok <- validate_pattern(object),
         true <- is_map(options) || {:error, :invalid_conclusion_options} do
      :ok
    end
  end

  defp validate_conclusion(other), do: {:error, {:invalid_conclusion, other}}

  defp validate_conclusion_predicate(nil), do: {:error, :missing_conclusion_predicate}
  defp validate_conclusion_predicate(_predicate), do: :ok
end
