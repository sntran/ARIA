defmodule ARIA.Template do
  @moduledoc """
  Templates of HTML, with the places of a page that can change.

      ~HTML\"\"\"
      <h1>{{product.name}}</h1>
      <p>Stock: {{place "stock", product.stock}}</p>
      <a href="/products/{{product.id}}/edit">Edit</a>
      <input name="count" max="{{product.stock}}" disabled="{{product.stock == 0}}">
      <%= if product.stock == 0 do %><p>Sold out</p><% end %>
      \"\"\"

  The variables of the function are the variables of the template:

    * `{{value}}` is an expression of Elixir, in text or in the quotes of an attribute.
    * When an attribute is only a value, `nil` and `false` remove the attribute, and `true`
      gives it no value.
    * `<%= if ... do %>` and the other tags of `EEx` are for a condition and a loop.

  The syntax `{{value}}` is the one of two proposals for the element `<template>`:
  [DOM Parts](https://github.com/WICG/webcomponents/blob/gh-pages/proposals/DOM-Parts-Declarative-Template.md)
  and
  [Template Instantiation](https://github.com/WICG/webcomponents/blob/gh-pages/proposals/Template-Instantiation.md).
  The server puts the values in the HTML: a browser does not need to know the syntax.

  The template escapes each value: a value cannot add a tag to the page. But it does not
  examine a URL: make sure that a link of a user starts with `https://`.

  In a comment, and in the elements `<script>` and `<style>`, `{{` is usual text. In
  a different place, write `{&lbrace;` for this text. One brace is always usual text.

  `ARIA.Live` compares two versions of a page, and sends only the places that are
  different. A value that is not in a place changes the place around it.
  """

  @behaviour EEx.Engine

  alias ARIA.Template.Values

  @typedoc "The result of `~HTML`: its texts, and its places."
  @opaque t :: {:safe, term()}

  @doc "A template. See the module."
  defmacro sigil_HTML({:<<>>, meta, [text]}, []) do
    EEx.compile_string(text,
      engine: __MODULE__,
      file: __CALLER__.file,
      line: __CALLER__.line + if(meta[:indentation], do: 1, else: 0),
      indentation: meta[:indentation] || 0
    )
  end

  @doc ~S"""
  A place with a name, such as `<?start name="stock-3">5<?end>`. The names of the places
  of a page are different from each other.
  """
  def place(name, value), do: {:place, parts(name), parts(value)}

  @doc "A list. Each item is a place."
  def list(name, items),
    do: {:list, parts(name), Enum.map(items, fn {:place, _name, _content} = item -> item end)}

  @doc """
  A value only for the first request: the `value` of an input that the user changes, or
  a nonce that is different for each request. A different value does not change the page.
  """
  def initial(value), do: {:initial, value}

  @doc """
  The text of the element `<title>` in `c:ARIA.Live.document/2`. A different text changes
  the title of an open page.
  """
  def title(text), do: {:title, to_string(text)}

  @doc "HTML that the template does not escape. Never give it the text of a user."
  def raw(html), do: {:safe, IO.iodata_to_binary(html)}

  @doc "The HTML of a template, with the markers of its places, as iodata."
  def to_iodata({:safe, parts}), do: to_iodata(parts)
  def to_iodata({:initial, value}), do: to_iodata(parts(value))
  def to_iodata({:title, text}), do: parts(text)

  def to_iodata({:place, name, content}),
    do: [~s(<?start name="#{name}">), to_iodata(content), "<?end>"]

  def to_iodata({:list, name, items}), do: to_iodata({:place, name, [items, last(name)]})
  def to_iodata(parts) when is_list(parts), do: Enum.map(parts, &to_iodata/1)
  def to_iodata(text) when is_binary(text), do: text

  @doc false
  def last(name), do: ~s(<?marker name="#{name}-last">)

  @doc false
  def parts({:safe, parts}), do: parts
  def parts({kind, _name, _content} = place) when kind in [:place, :list], do: place
  def parts({kind, _value} = part) when kind in [:initial, :title], do: part
  def parts(list) when is_list(list), do: Enum.map(list, &parts/1)
  def parts(number) when is_integer(number), do: Integer.to_string(number)

  def parts(value) do
    String.replace(to_string(value), ["&", "<", ">", "\"", "'"], fn <<char>> -> "&##{char};" end)
  end

  @doc false
  # The name has the space in front of it.
  def attribute(_name, value) when value in [nil, false], do: ""
  def attribute(name, true), do: name
  def attribute(name, {:initial, value}), do: {:initial, {:safe, attribute(name, value)}}

  def attribute(name, value), do: [name, ~s(="), quoted(value), ~s(")]

  @doc false
  def quoted({kind, name, _content}) when kind in [:place, :list],
    do: raise(ArgumentError, "an attribute cannot have a place, such as #{inspect(name)}")

  def quoted(value), do: parts(value)

  # The state of the engine has the code and the parts, each from the last to the first,
  # and the place in the HTML.
  @impl EEx.Engine
  def init(options), do: {[], [], {:text, options[:file]}}

  @impl EEx.Engine
  def handle_begin({_code, _parts, html}), do: {[], [], html}

  @impl EEx.Engine
  def handle_text({code, parts, {where, file}}, meta, text) do
    {found, where} = Values.parse(text, where, meta[:line], file)
    Enum.reduce(found, {code, parts, {where, file}}, &add/2)
  end

  @impl EEx.Engine
  def handle_expr(state, "=", expr), do: add({:value, expr}, state)
  def handle_expr({code, parts, html}, "", expr), do: {[expr | code], parts, html}

  defp add(text, {code, parts, html}) when is_binary(text), do: {code, [text | parts], html}

  defp add(value, {code, parts, html}) do
    part = Macro.var(:"part#{length(code)}", __MODULE__)

    value =
      case value do
        {:value, expr} ->
          quote(do: unquote(__MODULE__).parts(unquote(expr)))

        {:quoted, expr} ->
          quote(do: unquote(__MODULE__).quoted(unquote(expr)))

        {:attribute, name, expr} ->
          quote(do: unquote(__MODULE__).attribute(unquote(name), unquote(expr)))
      end

    {[quote(do: unquote(part) = unquote(value)) | code], [part | parts], html}
  end

  @impl EEx.Engine
  def handle_end(state), do: handle_body(state)

  @impl EEx.Engine
  def handle_body({code, parts, _html}) do
    quote do
      unquote_splicing(Enum.reverse(code))
      {:safe, unquote(Enum.reverse(parts))}
    end
  end
end
