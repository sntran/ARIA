defmodule ARIA.Live.Changes do
  @moduledoc false
  # The changes between two versions of a page: a `<template for>` for each place that is
  # different. A page is the parts of its template: see `ARIA.Template.Engine`.
  #
  # The name of a place in the HTML is the way to it, such as `2.product-3.1`: the value 1 of
  # the item `product-3` of the list 2. Thus a component can be in a page more than one time.
  #
  # A version is a hash of the text with no places in it, and a hash of all. Two pages with
  # the same first hash have the same places.

  import ARIA.Template, only: [to_iodata: 1]

  @doc "The HTML of a page, with the markers of its places, as iodata."
  def html(page), do: [~s(<?start name="page">), html(page, ""), "<?end>"]

  @doc "The HTML that changes the page `old` to the page `new`, as iodata."
  def changes(old, new) do
    with :different <- compare(old, new, ""), do: template("page", html(new))
  end

  @doc """
  The HTML for a page that the browser has already, with its version. The content of
  that page is not known: for a different version, the result has all the smallest places,
  thus the forms around them keep their text.
  """
  def changes_since(version, page) do
    [shape, _hash] = String.split(version(page), ".")

    cond do
      version == version(page) -> []
      String.starts_with?(version, shape <> ".") -> places(page, "")
      true -> template("page", html(page))
    end
  end

  def version(page), do: "#{hash(shape(page))}.#{hash(page)}"

  @doc """
  The title of a document, as HTML, and the hash of the other parts. The browser can show
  a different page with no load when the two documents have the same hash.
  """
  def document(document) do
    html = document |> fixed() |> IO.iodata_to_binary()

    case Regex.run(~r/<title\b[^>]*>(.*?)<\/title\s*>/is, html, return: :index) do
      [_all, {start, length}] ->
        <<before::binary-size(^start), title::binary-size(^length), rest::binary>> = html
        {title, hash([before, rest])}

      nil ->
        {nil, hash(html)}
    end
  end

  # The HTML with no values that are only for the first request.
  defp fixed({kind, _value}) when kind in [:initial, :id], do: ""
  defp fixed({_kind, _name, parts}), do: fixed(parts)
  defp fixed(parts) when is_list(parts), do: Enum.map(parts, &fixed/1)
  defp fixed(text), do: text

  # The result is the HTML of the changes, or `:different` when a text that is not
  # in a smaller place is different: the place around it then changes.
  defp compare(same, same, _path), do: []

  defp compare({:place, name, old}, {:place, name, new} = place, path) do
    with :different <- compare(old, new, path <> name <> "."), do: patch(place, path)
  end

  # When the items that stay have a new sequence, or no item stays, the list
  # changes as one place.
  defp compare({:list, name, old}, {:list, name, new} = list, path) do
    {before, now} = {names(old), names(new)}
    removed = before -- now
    stay = before -- removed
    items = path <> name <> "."

    if stay == now -- (now -- stay) and (stay != [] or old == []),
      do: [Enum.map(removed, &template(items <> &1, "")), items(path <> name, old, new)],
      else: patch(list, path)
  end

  # A value that was a list, and is now a text.
  defp compare({_kind, name, _old}, {_other, name, _new} = place, path), do: patch(place, path)

  defp compare({:initial, _old}, {:initial, _new}, _path), do: []

  # The name of an item, and the text, have the `id` too.
  defp compare({:id, _old}, {:id, _new}, _path), do: []

  defp compare([old | olds], [new | news], path) do
    with html when html != :different <- compare(old, new, path),
         more when more != :different <- compare(olds, news, path),
         do: [html | more]
  end

  defp compare(_old, _new, _path), do: :different

  # A new item goes in front of the next item that stays: the two replace that
  # item. After the last one, the list has a marker.
  defp items(list, old, new) do
    path = list <> "."
    old = Map.new(old, fn {:place, name, _parts} = item -> {name, item} end)

    {html, added} =
      Enum.reduce(new, {[], []}, fn {:place, name, _parts} = item, {html, added} ->
        case old do
          %{^name => same} when added == [] ->
            {[html, compare(same, item, path)], []}

          %{^name => _same} ->
            {[html, template(path <> name, [added, html(item, path)])], []}

          %{} ->
            {html, [added, html(item, path)]}
        end
      end)

    if added == [],
      do: html,
      else: [html, template(list <> "-last", [added, last(list)])]
  end

  defp patch({_kind, name, _parts} = place, path), do: template(path <> name, html(place, path))
  defp template(name, html), do: [~s(<template for="), name, ~s(">), html, "</template>"]

  defp names(items), do: Enum.map(items, fn {:place, name, _parts} -> name end)

  defp html({:place, name, text}, path) when is_binary(text),
    do: [~s(<?start name="), path, name, ~s(">), text, "<?end>"]

  defp html({:place, name, parts}, path) do
    place = path <> name
    [~s(<?start name="), place, ~s(">), html(parts, place <> "."), "<?end>"]
  end

  defp html({:list, name, items}, path) do
    list = path <> name
    [~s(<?start name="), list, ~s(">), html(items, list <> "."), last(list), "<?end>"]
  end

  defp html(parts, path) when is_list(parts), do: Enum.map(parts, &html(&1, path))
  defp html(part, _path), do: to_iodata(part)

  # The end of a list: a place for new items.
  defp last(list), do: [~s(<?marker name="), list, ~s(-last">)]

  # The changes of all the smallest places, and of the lists.
  defp places({:place, name, parts} = place, path) do
    with [] <- places(parts, path <> name <> "."), do: [patch(place, path)]
  end

  defp places({:list, _name, _items} = list, path), do: [patch(list, path)]
  defp places(parts, path) when is_list(parts), do: Enum.flat_map(parts, &places(&1, path))
  defp places(_text, _path), do: []

  # The text of a place with no smaller places can be different.
  defp shape({:place, name, parts}),
    do: if(places?(parts), do: [name, shape(parts)], else: name)

  defp shape({:list, name, _items}), do: name
  defp shape({kind, _value}) when kind in [:initial, :id], do: ""
  defp shape(parts) when is_list(parts), do: Enum.map(parts, &shape/1)
  defp shape(text), do: text

  defp places?(parts) when is_list(parts), do: Enum.any?(parts, &places?/1)
  defp places?(part), do: match?({_kind, _name, _parts}, part)

  defp hash(term), do: :erlang.phash2(term, 4_294_967_296)
end
