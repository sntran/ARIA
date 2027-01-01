defmodule ARIA.Template do
  @moduledoc """
  Templates of HTML. `ARIA.Live` finds the values that change, and sends only these.

      ~HTML\"\"\"
      <h1>{{product.name}}</h1>
      <p>Stock: {{product.stock}}</p>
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

  ## The changes of a page

  `ARIA.Live` compares two versions of a page, and sends only the places that are
  different. A template needs no mark for this:

    * Each value in text is a place, and each condition and loop.
    * A value in an attribute is not a place: the smallest place around it changes. This is
      also true in `<title>`, `<textarea>`, `<svg>`, `<math>`, and a shadow root.
    * Each item of a loop is a place. Its name is the `id` of its first element:

          <%= for product <- products do %>
            <tr id="product-{{product.id}}"><td>{{product.name}}</td></tr>
          <% end %>

      With no `id`, the name is the number of the item. To remove an item then changes
      each item after it.

  A change replaces all the HTML of its place, with the text that the user typed in it. Put
  a component around a value in an attribute to make its change smaller.

  A marker of HTML is at the start and at the end of each place. Write `<tbody>` in
  a table: a browser adds this element if it is not there, and the two markers are then in
  different elements.
  """

  alias ARIA.Template.Engine

  @typedoc """
  The result of `~HTML`, or of `~H` of Phoenix LiveView: see the guide
  [Templates of LiveView](liveview-templates.md).
  """
  @type t :: {:safe, term()} | struct()

  @doc "A template. See the module."
  defmacro sigil_HTML({:<<>>, meta, [text]}, []) do
    EEx.compile_string(text,
      engine: Engine,
      file: __CALLER__.file,
      line: __CALLER__.line + if(meta[:indentation], do: 1, else: 0),
      indentation: meta[:indentation] || 0
    )
  end

  @doc """
  A value only for the first request: the `value` of an input that the user changes, or
  a nonce that is different for each request. A different value does not change the page.
  """
  def initial(value), do: {:safe, [{:initial, value}]}

  @doc "HTML that the template does not escape. Never give it the text of a user."
  def raw(html), do: {:safe, IO.iodata_to_binary(html)}

  @doc "The HTML of a template as iodata, with no markers of its places."
  def to_iodata({:safe, parts}), do: to_iodata(parts)
  def to_iodata({:place, _name, parts}), do: to_iodata(parts)
  def to_iodata({:list, _name, items}), do: to_iodata(items)
  def to_iodata({:initial, value}), do: to_iodata(Engine.flat(value))
  def to_iodata({:id, _parts}), do: []
  def to_iodata(parts) when is_list(parts), do: Enum.map(parts, &to_iodata/1)
  def to_iodata(text) when is_binary(text), do: text
  def to_iodata(template), do: template |> Engine.parts() |> to_iodata()
end
