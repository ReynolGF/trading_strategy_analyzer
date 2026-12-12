defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.InferenceTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.{Fact, Inference, Rule}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Inference.Result

  defp fact(subject, predicate, object, attrs \\ %{}) do
    Fact.new(Map.merge(%{subject: subject, predicate: predicate, object: object}, attrs))
  end

  defp rule(id, conditions, conclusions, attrs \\ %{}) do
    struct(
      %Rule{id: id, conditions: conditions, conclusions: conclusions, version: "test"},
      attrs
    )
  end

  test "activa una regla y conserva procedencia y evidencias" do
    facts = [
      fact({:strategy, "s1"}, :status, :active),
      fact({:strategy, "s1"}, :category, :trend_following)
    ]

    rules = [
      rule(
        :eligible,
        {:all,
         [
           {:fact, {:strategy, {:var, :sid}}, :status, :active},
           {:fact, {:strategy, {:var, :sid}}, :category, :trend_following}
         ]},
        [{:assert, {:strategy, {:var, :sid}}, :eligibility, :eligible}]
      )
    ]

    assert {:ok, result} = Inference.run(facts, rules)
    assert result.status == :complete
    assert result.conflicts == []

    derived = Enum.find(result.facts, &(&1.predicate == :eligibility))
    assert derived.subject == {:strategy, "s1"}
    assert derived.rule_id == :eligible
    assert length(derived.evidence_ids) == 2
    assert result.trace != []
  end

  test "encadena dos reglas hasta punto fijo" do
    facts = [fact({:strategy, "s1"}, :status, :active)]

    rules = [
      rule(
        :one,
        {:fact, {:strategy, {:var, :sid}}, :status, :active},
        [{:assert, {:strategy, {:var, :sid}}, :stage, :one}]
      ),
      rule(
        :two,
        {:fact, {:strategy, {:var, :sid}}, :stage, :one},
        [{:assert, {:strategy, {:var, :sid}}, :stage, :two}]
      )
    ]

    assert {:ok, result} = Inference.run(facts, rules)
    assert Enum.any?(result.facts, &(&1.predicate == :stage and &1.object == :two))
    assert result.fired_rules == [:one, :two]
  end

  test "deduplica por identidad semántica" do
    facts = [fact({:strategy, "s1"}, :status, :active)]

    rules = [
      rule(:a, {:fact, {:strategy, {:var, :sid}}, :status, :active}, [
        {:assert, {:strategy, {:var, :sid}}, :eligibility, :eligible}
      ]),
      rule(:b, {:fact, {:strategy, {:var, :sid}}, :status, :active}, [
        {:assert, {:strategy, {:var, :sid}}, :eligibility, :eligible}
      ])
    ]

    assert {:ok, result} = Inference.run(facts, rules)
    assert Enum.count(result.facts, &(&1.predicate == :eligibility)) == 1
  end

  test "un ciclo termina en punto fijo" do
    facts = [fact({:strategy, "s1"}, :stage, :a)]

    rules = [
      rule(:a_to_b, {:fact, {:strategy, {:var, :sid}}, :stage, :a}, [
        {:assert, {:strategy, {:var, :sid}}, :stage, :b}
      ]),
      rule(:b_to_a, {:fact, {:strategy, {:var, :sid}}, :stage, :b}, [
        {:assert, {:strategy, {:var, :sid}}, :stage, :a}
      ])
    ]

    assert {:ok, result} = Inference.run(facts, rules, max_iterations: 10)
    assert result.status == :complete
    assert Enum.count(result.facts) == 2
  end

  test "el límite de iteraciones se reporta como limit_reached" do
    facts = [fact({:strategy, "s1"}, :stage, :a)]

    rules = [
      rule(:a_to_b, {:fact, {:strategy, {:var, :sid}}, :stage, :a}, [
        {:assert, {:strategy, {:var, :sid}}, :stage, :b}
      ])
    ]

    assert {:ok, result} = Inference.run(facts, rules, max_iterations: 1)
    assert result.status == :limit_reached
    assert result.limit == :max_iterations
  end

  test "detecta conflictos funcionales y conserva ambos hechos" do
    facts = [
      fact({:strategy, "s1"}, :eligibility, :eligible),
      fact({:strategy, "s1"}, :eligibility, :excluded)
    ]

    assert {:ok, result} = Inference.run(facts, [])
    assert length(result.conflicts) == 1
    assert Enum.count(result.facts, &(&1.predicate == :eligibility)) == 2
  end

  test "la negación por ausencia solo funciona con predicado cerrado" do
    rule =
      rule(
        :allowed,
        {:not_fact, {:strategy, "s1"}, :blocked, :yes},
        [{:assert, {:strategy, "s1"}, :allowed, :yes}]
      )

    assert {:ok, open_result} = Inference.run([], [rule])
    assert open_result.unknown != []
    refute Enum.any?(open_result.facts, &(&1.predicate == :allowed))

    assert {:ok, closed_result} =
             Inference.run([], [rule], closed_predicates: [:blocked])

    assert Enum.any?(closed_result.facts, &(&1.predicate == :allowed))
  end

  test "un operando no ligado produce unknown y no dispara la regla" do
    rule =
      rule(
        :unknown_compare,
        {:compare, {:var, :missing}, :gt, 0},
        [{:assert, {:strategy, "s1"}, :eligible, :yes}]
      )

    assert {:ok, result} = Inference.run([], [rule])
    assert result.unknown != []
    refute Enum.any?(result.facts, &(&1.predicate == :eligible))
  end

  test "explica un hecho derivado con su regla y evidencias" do
    facts = [fact({:strategy, "s1"}, :status, :active)]

    rules = [
      rule(:eligible, {:fact, {:strategy, {:var, :sid}}, :status, :active}, [
        {:assert, {:strategy, {:var, :sid}}, :eligibility, :eligible}
      ])
    ]

    assert {:ok, result} = Inference.run(facts, rules)
    derived = Enum.find(result.facts, &(&1.predicate == :eligibility))
    assert {:ok, explanation} = Inference.explain(result, derived)
    assert explanation.rule.id == :eligible
    assert length(explanation.evidence) == 1
  end

  test "el resultado expone complete?/1 y consistent?/1" do
    assert {:ok, result} = Inference.run([], [])
    assert Result.complete?(result)
    assert Result.consistent?(result)
  end

  test "rechaza reglas con operadores desconocidos" do
    invalid = %Rule{id: :bad, conditions: {:bogus, []}, conclusions: [%{}]}

    assert {:error, {:invalid_rules, _}} = Inference.run([], [invalid])
  end

  test "evalúa primero las reglas de mayor prioridad" do
    facts = [fact({:strategy, "s1"}, :status, :active)]

    low =
      rule(
        :low,
        {:fact, {:strategy, {:var, :sid}}, :status, :active},
        [{:assert, {:strategy, {:var, :sid}}, :stage, :low}],
        priority: 1
      )

    high =
      rule(
        :high,
        {:fact, {:strategy, {:var, :sid}}, :status, :active},
        [{:assert, {:strategy, {:var, :sid}}, :stage, :high}],
        priority: 10
      )

    assert {:ok, result} = Inference.run(facts, [low, high])
    assert Enum.map(result.trace, & &1.rule_id) == [:high, :low]
  end

  test "rechaza una prioridad que no sea entera" do
    invalid = %Rule{
      id: :bad_priority,
      conditions: {:fact, {:strategy, "s1"}, :status, :active},
      conclusions: [{:assert, {:strategy, "s1"}, :stage, :ok}],
      priority: "alta"
    }

    assert {:error, {:invalid_rules, [{:bad_priority, {:invalid_priority, "alta"}}]}} =
             Inference.run([], [invalid])
  end
end
