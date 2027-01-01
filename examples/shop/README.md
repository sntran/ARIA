# The shop

An example of ARIA: a list of products and a page for each product. Each change goes to
all open pages.

- `lib/shop.ex`: the routes.
- `lib/shop/list.ex`: a page with a list, a search, and two forms.
- `lib/shop/product.ex`: a page with commands, a component with a declarative shadow root,
  and the data for a search engine, which changes with the page.
- `lib/shop/products.ex`: the data, in the memory of one process.

## On this computer

```shell
mix deps.get
mix run --no-halt
```

Open <http://localhost:4000>. The variable `PORT` gives a different port.

## On Cloudflare Workers

[BEAM.com](https://github.com/sntran/BEAM.com) makes one file of the release, `app.com`,
and runs it in a Worker. It needs Node.js, and no Elixir:

```shell
npm ci
npm run build
npm run dev        # the Worker on this computer
npm run preview    # a preview of the current branch
npm run deploy     # the Worker
```

One Durable Object runs one VM with the process of each open page. When nobody has a page
open, Cloudflare stops the object, and the next visitor gets a new shop. Each visitor can
change the shop for all visitors.

## A preview of each pull request

Connect the repository to the Worker one time: in the dashboard of Cloudflare, Workers &
Pages, the Worker `aria`, Settings, Build. Cloudflare then builds each push, and writes the
URL of the preview in the pull request.

| Setting | Value |
| --- | --- |
| Root directory | `examples/shop` |
| Build command | `npm run build` |
| Deploy command | `npm run deploy` |
| Preview command | `npm run preview` |
