// These Medusa tests put literal percent wildcards into the URL. Encode the
// query value on the client so strict HTTP parsing sees a valid URI.
export function searchClient(api) {
  return {
    post:api.post.bind(api), delete:api.delete.bind(api),
    get(path,options) {
      const wildcard = /^\/admin\/(?:reservations\?description\[\$ilike\]|price-lists\?q)=/.exec(path)
      if (wildcard) {
        const prefix = wildcard[0]
        path = prefix + path.slice(prefix.length).replaceAll("%","%25")
      }
      return api.get(path,options)
    },
  }
}
