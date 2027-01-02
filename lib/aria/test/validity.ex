defmodule ARIA.Test.Validity do
  @moduledoc false
  # The rules of a browser for the values of a form: "Constraints" in the HTML Standard.

  import ARIA.HTML, only: [get: 2]

  alias ARIA.Accessibility
  alias ARIA.Test.Document
  alias Web.URL

  @doc """
  The names of the fields whose value is not correct, with the name of the fault in
  `ValidityState` of the HTML Standard. The browser does not send such a form.
  """
  def faults(page, form) do
    for {element, _around} = place <- Document.controls(page, form),
        Accessibility.field?(element),
        not Document.disabled?(place) and get(element, "readonly") == nil,
        fault = fault(page, form, element, Document.type(element)),
        do: {Accessibility.name(page, place), fault}
  end

  defp fault(page, form, field, "radio") do
    group = Document.group(page, form, field)
    has? = fn attribute -> Enum.any?(group, &(get(&1, attribute) != nil)) end
    if has?.("required") and not has?.("checked"), do: "valueMissing"
  end

  defp fault(_page, _form, field, type) do
    required? = get(field, "required") != nil

    case type do
      "checkbox" -> if required? and get(field, "checked") == nil, do: "valueMissing"
      "file" -> if required? and field.files == [], do: "valueMissing"
      _text -> text_fault(field, type, required?, Document.texts(field))
    end
  end

  defp text_fault(_field, _type, required?, values) when values in [[], [""]],
    do: if(required?, do: "valueMissing")

  defp text_fault(_field, "select", _required?, _values), do: nil

  defp text_fault(field, type, _required?, [value]) do
    cond do
      not type?(type, value) ->
        "typeMismatch"

      not pattern?(get(field, "pattern"), value) ->
        "patternMismatch"

      field.default != nil and String.length(value) < number(get(field, "minlength"), 0) ->
        "tooShort"

      true ->
        range_fault(field, type, value)
    end
  end

  defp type?("email", value) do
    label = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
    value =~ Regex.compile!("\\A[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@#{label}(?:\\.#{label})*\\z", "i")
  end

  defp type?("url", value), do: URL.can_parse(value)
  defp type?(_type, _value), do: true

  defp pattern?(nil, _value), do: true

  defp pattern?(pattern, value) do
    case Regex.compile("\\A(?:#{pattern})\\z", "u") do
      {:ok, regex} -> value =~ regex
      # Erlang cannot read each pattern of JavaScript.
      {:error, _reason} -> true
    end
  end

  defp range_fault(field, type, value) when type in ["number", "range"] do
    value = number(value, 0)
    min = number(get(field, "min"), nil)

    cond do
      min != nil and value < min -> "rangeUnderflow"
      value > number(get(field, "max"), value) -> "rangeOverflow"
      steps?(field, value - (min || number(get(field.default || field, "value"), 0))) -> nil
      true -> "stepMismatch"
    end
  end

  # The texts of these types have the sequence of their dates.
  defp range_fault(field, type, value)
       when type in ["date", "datetime-local", "month", "time", "week"] do
    cond do
      value < (get(field, "min") || value) -> "rangeUnderflow"
      value > (get(field, "max") || value) -> "rangeOverflow"
      true -> nil
    end
  end

  defp range_fault(_field, _type, _value), do: nil

  defp steps?(field, distance) do
    steps = distance / number(get(field, "step"), 1)
    get(field, "step") == "any" or abs(steps - round(steps)) < 1.0e-6
  end

  @doc "The number of a text, or the other value."
  def number(text, other) do
    case text && Float.parse(text) do
      {number, ""} -> number
      _other -> other
    end
  end
end
