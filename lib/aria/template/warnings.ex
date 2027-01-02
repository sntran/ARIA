defmodule ARIA.Template.Warnings do
  @moduledoc false
  # Tells the faults of a template for a screen reader, when the template compiles.

  alias ARIA.Accessibility
  alias ARIA.HTML
  alias ARIA.Template.Values

  def warn(text, options, env) do
    {:ok, tokens} = EEx.tokenize(text, options)
    first = options[:line]

    {html, _where} =
      Enum.reduce(tokens, {"", {:text, 0}}, fn token, {html, where} ->
        add(token, {at_line(html, first, token), where}, options[:file])
      end)

    for {line, text} <- html |> HTML.parse(line: first) |> Accessibility.faults(template: true),
        do: IO.warn(text, %{env | line: line})
  end

  # Puts the text of a token on its line: the code before it can have more than one line.
  defp at_line(html, first, token) do
    line = first + length(:binary.matches(html, "\n"))
    html <> String.duplicate("\n", elem(token, tuple_size(token) - 1).line - line)
  end

  # The HTML of the template, with `\0` for each value.
  defp add({:text, text, %{line: line}}, {html, where}, file) do
    {parts, where} = text |> to_string() |> Values.parse(where, line, file)
    {html <> Enum.map_join(parts, &part/1), where}
  end

  defp add({:expr, ~c"=", _code, _meta}, {html, where}, _file), do: {html <> "\0", where}
  defp add(_token, state, _file), do: state

  defp part(text) when is_binary(text), do: text
  defp part({:lines, number}), do: String.duplicate("\n", number)
  defp part({:attribute, name, _value}), do: ~s(#{name}="\0")
  defp part({:open, _name, _value?}), do: ""
  defp part({:close, _name}), do: ""
  defp part({_kind, _value}), do: "\0"
end
