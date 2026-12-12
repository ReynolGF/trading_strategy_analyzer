defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Fact do
  @moduledoc """
  Hecho tipado del motor declarativo.

  La identidad semántica se define por `{subject, predicate, object}` (o por
  `{subject, predicate, {:value, value}}` cuando el hecho es numérico). La
  procedencia, evidencias y vigencia acompañan al hecho, pero no alteran su
  identidad.

  Los sujetos y objetos pueden ser átomos, strings, números o tuplas. Las
  tuplas se conservan en memoria y se serializan a listas solo en la frontera
  de persistencia (`TradingStrategyAnalyzer.PortfolioEngine.Support.JSON`).
  """

  @enforce_keys [:subject, :predicate]
  defstruct id: nil,
            subject: nil,
            predicate: nil,
            object: nil,
            value: nil,
            unit: nil,
            confidence: nil,
            source: nil,
            evidence_ids: [],
            observed_at: nil,
            valid_until: nil,
            snapshot_id: nil,
            rule_id: nil,
            rule_version: nil,
            step: 0,
            metadata: %{}

  @type t :: %__MODULE__{
          id: String.t() | nil,
          subject: term(),
          predicate: atom(),
          object: term(),
          value: Decimal.t() | number() | nil,
          unit: String.t() | nil,
          confidence: number() | nil,
          source: map() | nil,
          evidence_ids: [String.t()],
          observed_at: DateTime.t() | nil,
          valid_until: DateTime.t() | nil,
          snapshot_id: String.t() | nil,
          rule_id: atom() | String.t() | nil,
          rule_version: term(),
          step: non_neg_integer(),
          metadata: map()
        }

  @doc "Construye un hecho validando los campos mínimos."
  def new(attrs) when is_map(attrs) do
    attrs = normalize_keys(attrs)

    fact = %__MODULE__{
      id: Map.get(attrs, :id),
      subject: Map.get(attrs, :subject),
      predicate: Map.get(attrs, :predicate),
      object: Map.get(attrs, :object),
      value: normalize_value(Map.get(attrs, :value)),
      unit: Map.get(attrs, :unit),
      confidence: Map.get(attrs, :confidence),
      source: Map.get(attrs, :source),
      evidence_ids: Map.get(attrs, :evidence_ids) || [],
      observed_at: Map.get(attrs, :observed_at),
      valid_until: Map.get(attrs, :valid_until),
      snapshot_id: Map.get(attrs, :snapshot_id),
      rule_id: Map.get(attrs, :rule_id),
      rule_version: Map.get(attrs, :rule_version),
      step: Map.get(attrs, :step) || 0,
      metadata: Map.get(attrs, :metadata) || %{}
    }

    %{fact | id: fact.id || deterministic_id(fact)}
  end

  @doc "Identidad semántica estable usada para deduplicar."
  def key(%__MODULE__{subject: subject, predicate: predicate, object: object, value: value}) do
    object_key = if is_nil(object), do: {:value, normalize_key_value(value)}, else: object
    {subject, predicate, object_key}
  end

  @doc "Clave que debe ser funcional (un único valor) para un sujeto/predicado."
  def functional_key(%__MODULE__{subject: subject, predicate: predicate}),
    do: {subject, predicate}

  @doc "Valor numérico normalizado, si el hecho representa una métrica."
  def numeric_value(%__MODULE__{value: value}) when is_nil(value), do: nil
  def numeric_value(%__MODULE__{value: %Decimal{} = value}), do: value

  def numeric_value(%__MODULE__{value: value}) when is_integer(value), do: Decimal.new(value)

  def numeric_value(%__MODULE__{value: value}) when is_float(value),
    do: Decimal.from_float(value)

  def numeric_value(%__MODULE__{value: value}) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> decimal
      _ -> nil
    end
  end

  def numeric_value(_), do: nil

  @doc "Serialización estable para auditoría."
  def to_map(%__MODULE__{} = fact) do
    %{
      id: fact.id,
      subject: fact.subject,
      predicate: fact.predicate,
      object: fact.object,
      value: fact.value,
      unit: fact.unit,
      confidence: fact.confidence,
      source: fact.source,
      evidence_ids: fact.evidence_ids,
      observed_at: fact.observed_at,
      valid_until: fact.valid_until,
      snapshot_id: fact.snapshot_id,
      rule_id: fact.rule_id,
      rule_version: fact.rule_version,
      step: fact.step,
      metadata: fact.metadata
    }
  end

  defp deterministic_id(%__MODULE__{} = fact) do
    payload = {
      fact.subject,
      fact.predicate,
      fact.object,
      normalize_key_value(fact.value),
      fact.rule_id,
      fact.rule_version
    }

    payload
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp normalize_key_value(nil), do: nil
  defp normalize_key_value(%Decimal{} = value), do: Decimal.to_string(value)
  defp normalize_key_value(value) when is_number(value), do: to_string(value)

  defp normalize_key_value(value) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> Decimal.to_string(decimal)
      _ -> value
    end
  end

  defp normalize_key_value(value), do: value

  defp normalize_value(%Decimal{} = value), do: value

  defp normalize_value(value) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> decimal
      _ -> value
    end
  end

  defp normalize_value(value), do: value

  defp normalize_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn {key, value} ->
      key =
        if is_binary(key) do
          try do
            String.to_existing_atom(key)
          rescue
            ArgumentError -> key
          end
        else
          key
        end

      {key, value}
    end)
  end
end
