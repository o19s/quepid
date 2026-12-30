# Security rules for code

What code in Quepid must do to keep users' data and the server's network safe, for contributors and
the coding agents working with them. Read it before you write code that contacts an address a user
entered, stores a password or key, looks up a record from a request, shares something, or exports
data.

How to run Quepid securely lives elsewhere: encryption keys in
[ENCRYPTION_SETUP.md](./ENCRYPTION_SETUP.md), and allowing internal search engines in
[DEVELOPER_GUIDE.md — Proxying to internal search engines](../DEVELOPER_GUIDE.md#proxying-to-internal-search-engines).

Some older code doesn't follow every rule here. Follow them in new code and in code you change; report
other gaps you find instead of copying them.

## 1. Check the address before you contact it

Quepid's server can often reach machines that its users can't. If a user can choose the address,
they could use Quepid to read from those machines. The Proxy Allowlist (`ProxyAllowlist`) decides
which addresses are allowed: internal ones are refused unless an administrator has added them.

- This applies to every address a user can influence: a search endpoint, a connection, an image URL
  in a document.
- Call `ProxyAllowlist#allowed_addresses(host)` before the first request. `nil` means refuse. It
  raises an error when the host can't be found, so handle that too.
- Check it in your own code. `LlmConnection` and `HttpClientService` only send the request.
- Don't follow redirects, unless you check each new address as well. `DocumentImage` doesn't follow
  them.
- Where you can, connect to the address you checked, so that DNS can't give another answer in
  between. `PostgresSearchService` does this.
- When an address is refused, say so, and point to the Proxy Allowlist. Don't work around it.

## 2. Keep passwords and keys secret

- Store them with `encrypts`, and add the attribute to the table in
  [ENCRYPTION_SETUP.md](./ENCRYPTION_SETUP.md).
- Before adding a new one, check whether a `Connection` can hold it.
- Show them masked in forms and API responses (`Connection::MASKED_SECRET`, `MaskableCredential`),
  and treat a masked value that comes back as "unchanged". The one exception is a search endpoint
  that the browser contacts directly (`MaskableCredential#api_basic_auth_credential`); don't add
  others.
- Keep them out of logs, error messages and URLs. A new parameter name must match one in
  `config/initializers/filter_parameter_logging.rb`.

## 3. Look records up through what the user may see

- Use `current_user.cases_involved_with` and the other `*_involved_with` methods, or `for_user`.
  Never use a plain `find` with an id from a request.
- This includes ids inside a form, such as a chosen scorer, connection or team.
- Seeing a record doesn't always mean being allowed to change it. For connections, ask
  `Connection#manageable_by?`.

## 4. Share through `TeamSharing`

It checks that the user belongs to the team and may see the record. It also keeps teams the user
can't see, which a form would otherwise remove.

## 5. Export CSV through `CsvExport`

It stops spreadsheets from running a value such as `=HYPERLINK(…)` as a formula.
