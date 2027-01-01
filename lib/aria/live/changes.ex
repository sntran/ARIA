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
  import ARIA.Template.Engine, only: [item: 1]

  # The first part of the names of the places in a document.
  @document "document."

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

  @doc """
  The version of a page and its document: a hash of the text of the page with no places in
  it, a hash of all, and the version of the document.
  """
  def version(page, document), do: "#{version(page)}.#{document_version(document)}"

  @doc "The versions of a page and of a document. A text of a user can be no version."
  def versions(version) do
    case String.split(version, ".") do
      [shape, hash, frame, all] -> {"#{shape}.#{hash}", "#{frame}.#{all}"}
      _other -> {"", ""}
    end
  end

  defp version(page), do: "#{hash(shape(page))}.#{hash(digest(page))}"

  @doc """
  The HTML of the document around a page, with the markers of its places. In a document that
  has places, the browser must not add the elements `<head>` and `<body>`: the two markers
  of a place would be in different elements.
  """
  def document_html(document, page) do
    html = IO.iodata_to_binary(around(document, page, @document))

    if :binary.match(html, ~s(<?start name="#{@document})) != :nomatch and
         not (html =~ ~r/<head[\s>]/i and html =~ ~r/<body[\s>]/i) do
      raise ArgumentError,
            "a document with values that can change needs the tags <head> and <body>"
    end

    html
  end

  @doc """
  The version of a document: a hash of the text around its places, and a hash of all. The
  browser can show a page with no load when the first hash is the same.
  """
  def document_version(document) when is_binary(document), do: document
  def document_version(document), do: "#{hash(frame(document))}.#{hash(fixed(document))}"

  @doc "Tells if the browser can show the document `new` with no load."
  def same_document?(old, new) do
    [old, new] = for document <- [old, new], do: hd(String.split(document_version(document), "."))
    old == new
  end

  @doc """
  The HTML that changes the document `old`, and the document that the browser then has. When
  a text that is not in a place is different, the browser keeps its document until it loads
  a page. `old` is only a version after a new connection.
  """
  def document_changes(same, same), do: {[], same}

  def document_changes(old, new) do
    cond do
      document_version(old) == document_version(new) -> {[], new}
      not same_document?(old, new) -> {[], old}
      is_binary(old) -> {outer_places(new, @document), new}
      true -> {compare(old, new, @document), new}
    end
  end

  # The document with no values that are only for the first request.
  defp fixed({:initial, _value}), do: ""
  defp fixed({:item, _, _, _, _} = item), do: item |> item() |> fixed()
  defp fixed({kind, name, parts}), do: {kind, name, fixed(parts)}
  defp fixed(parts) when is_list(parts), do: Enum.map(parts, &fixed/1)
  defp fixed(part), do: part

  # A place around the page has no markers: a change of it would remove the page.
  defp around({:page, _}, page, _path), do: page
  defp around({:item, _, _, _, _} = item, page, path), do: around(item(item), page, path)
  defp around(parts, page, path) when is_list(parts), do: Enum.map(parts, &around(&1, page, path))

  defp around({kind, name, parts} = place, page, path) do
    if page?(parts),
      do: around(parts, page, inside(kind, name, path)),
      else: html(place, path)
  end

  defp around(part, _page, _path), do: to_iodata(part)

  defp outer_places(parts, path) when is_list(parts),
    do: Enum.map(parts, &outer_places(&1, path))

  defp outer_places({:item, _, _, _, _} = item, path), do: outer_places(item(item), path)

  defp outer_places({kind, name, parts} = place, path) do
    if page?(parts),
      do: outer_places(parts, inside(kind, name, path)),
      else: patch(place, path)
  end

  defp outer_places(_part, _path), do: []

  defp frame({kind, name, parts}),
    do: if(page?(parts), do: [kind, name, frame(parts)], else: name)

  defp frame({:item, _, _, _, _} = item), do: frame(item(item))
  defp frame({_kind, _value}), do: ""
  defp frame(parts) when is_list(parts), do: Enum.map(parts, &frame/1)
  defp frame(text), do: text

  defp page?({:page, _}), do: true
  defp page?({:item, _, _, _, _} = item), do: page?(item(item))
  defp page?({_kind, _name, parts}), do: page?(parts)
  defp page?(parts) when is_list(parts), do: Enum.any?(parts, &page?/1)
  defp page?(_part), do: false

  # The result is the HTML of the changes, or `:different` when a text that is not
  # in a smaller place is different: the place around it then changes.
  defp compare(same, same, _path), do: []

  defp compare({kind, name, old}, {kind, name, new} = place, path)
       when kind in [:place, :element] do
    with :different <- compare(old, new, inside(kind, name, path)), do: patch(place, path)
  end

  # An item with the same values is the same: only the others get their parts.
  defp compare({:item, _, _, _, _} = old, {:item, _, _, _, _} = new, path),
    do: compare(item(old), item(new), path)

  # Most changes of a list add, remove, or change some items, and the other items keep their
  # sequence: one walk finds them. A list with a different change needs more work.
  defp compare({:list, name, old}, {:list, name, new} = list, path) do
    case walk(old, new, path <> name, {[], [], [], false}) do
      {removed, html, stay?} when stay? or old == [] -> [removed | html]
      {_removed, _html, false} -> patch(list, path)
      :different -> compare_lists(list, old, {names(old), names(new)}, path)
    end
  end

  # A value that was a list, and is now a text.
  defp compare({_kind, name, _old}, {_other, name, _new} = place, path), do: patch(place, path)

  # The name of an item, and the text, have the `id` too.
  defp compare({kind, _old}, {kind, _new}, _path), do: []

  defp compare([old | olds], [new | news], path) do
    with html when html != :different <- compare(old, new, path),
         more when more != :different <- compare(olds, news, path),
         do: [html | more]
  end

  defp compare(_old, _new, _path), do: :different

  # The result is the HTML that removes items, the HTML of the other changes, and if an item
  # stays. An item that goes to a different position can be removed and then added, thus the
  # HTML that removes items comes first.
  defp walk([], [], list, {removed, html, added, stay?}),
    do: {removed, [html | add_last(added, list)], stay?}

  defp walk([same | old], [same | new], list, {removed, html, [], _stay?}),
    do: walk(old, new, list, {removed, html, [], true})

  defp walk(
         [{:item, name, _, _, _} = item | old],
         [{:item, name, _, _, _} = new_item | new],
         list,
         {removed, html, added, _stay?}
       ),
       do: walk(old, new, list, {removed, [html | stay(item, new_item, added, list)], [], true})

  defp walk([item | old], [], list, changes), do: remove(item, old, [], list, changes)

  defp walk(
         [item | [{:item, name, _, _, _} | _] = old],
         [{:item, name, _, _, _} | _] = new,
         list,
         changes
       ),
       do: remove(item, old, new, list, changes)

  defp walk([], [item | new], list, changes), do: add(item, [], new, list, changes)

  defp walk(
         [{:item, name, _, _, _} | _] = old,
         [item | [{:item, name, _, _, _} | _] = new],
         list,
         changes
       ),
       do: add(item, old, new, list, changes)

  defp walk(_old, _new, _list, _changes), do: :different

  defp remove(item, old, new, list, {removed, html, added, stay?}) do
    removed = [removed | template(list <> "." <> elem(item, 1), "")]
    walk(old, new, list, {removed, html, added, stay?})
  end

  defp add(item, old, new, list, {removed, html, added, stay?}),
    do: walk(old, new, list, {removed, html, [added | html(item, list <> ".")], stay?})

  # When the items that stay have a new sequence, or no item stays, the list
  # changes as one place.
  defp compare_lists({:list, name, new} = list, old, {before, now}, path) do
    removed = before -- now
    stay = before -- removed
    items = path <> name <> "."

    if stay == now -- (now -- stay) and (stay != [] or old == []),
      do: [Enum.map(removed, &template(items <> &1, "")), items(path <> name, old, new)],
      else: patch(list, path)
  end

  # A new item goes in front of the next item that stays: the two replace that
  # item. After the last one, the list has a marker.
  defp items(list, old, new) do
    path = list <> "."
    old = Map.new(old, &{elem(&1, 1), &1})

    {html, added} =
      Enum.reduce(new, {[], []}, fn {:item, name, _, _, _} = item, {html, added} ->
        case old do
          %{^name => same} ->
            {[html | stay(same, item, added, list)], []}

          %{} ->
            {html, [added, html(item, path)]}
        end
      end)

    [html | add_last(added, list)]
  end

  defp stay(old, new, [], list), do: compare(old, new, list <> ".")

  defp stay(_old, {:item, name, _, _, _} = item, added, list),
    do: template(list <> "." <> name, [added | html(item, list <> ".")])

  defp add_last([], _list), do: []
  defp add_last(added, list), do: template(list <> "-last", [added, last(list)])

  defp patch({_kind, name, _parts} = place, path), do: template(path <> name, html(place, path))
  defp template(name, html), do: [~s(<template for="), name, ~s(">), html, "</template>"]

  defp names(items), do: Enum.map(items, &elem(&1, 1))

  defp html({:item, _, _, _, _} = item, path), do: html(item(item), path)

  defp html({:place, name, text}, path) when is_binary(text),
    do: [~s(<?start name="), path, name, ~s(">), text, "<?end>"]

  defp html({kind, name, parts}, path) when kind in [:place, :element] do
    [~s(<?start name="), path, name, ~s(">), html(parts, inside(kind, name, path)), "<?end>"]
  end

  defp html({:list, name, items}, path) do
    list = path <> name
    [~s(<?start name="), list, ~s(">), html(items, list <> "."), last(list), "<?end>"]
  end

  defp html(parts, path) when is_list(parts), do: Enum.map(parts, &html(&1, path))
  defp html(part, _path), do: to_iodata(part)

  # The first part of the names of the places in a place.
  defp inside(:element, _name, path), do: path
  defp inside(_kind, name, path), do: path <> name <> "."

  # The end of a list: a place for new items.
  defp last(list), do: [~s(<?marker name="), list, ~s(-last">)]

  # The changes of all the smallest places, and of the lists.
  defp places({kind, name, parts} = place, path) when kind in [:place, :element] do
    with [] <- places(parts, inside(kind, name, path)), do: [patch(place, path)]
  end

  defp places({:list, _name, _items} = list, path), do: [patch(list, path)]
  defp places(parts, path) when is_list(parts), do: Enum.flat_map(parts, &places(&1, path))
  defp places(_text, _path), do: []

  # The text of a place with no smaller places can be different.
  defp shape({kind, name, parts}) when kind in [:place, :element],
    do: if(places?(parts), do: [name, shape(parts)], else: name)

  defp shape({:list, name, _items}), do: name
  defp shape({_kind, _value}), do: ""
  defp shape(parts) when is_list(parts), do: Enum.map(parts, &shape/1)
  defp shape(text), do: text

  defp places?(parts) when is_list(parts), do: Enum.any?(parts, &places?/1)
  defp places?(part), do: match?({_kind, _name, _parts}, part)

  # The page with the hash of each item.
  defp digest({:list, name, items}), do: [name | Enum.map(items, &elem(&1, 4))]
  defp digest({kind, name, parts}), do: [kind, name, digest(parts)]
  defp digest(parts) when is_list(parts), do: Enum.map(parts, &digest/1)
  defp digest(part), do: part

  defp hash(term), do: :erlang.phash2(term, 4_294_967_296)
end
