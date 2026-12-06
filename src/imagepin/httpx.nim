## HTTP transport. The rest of the program only sees `Requester`, so the tests
## can put a fake in its place.

import std/[httpclient, net, base64, strutils]

type
  HttpResult* = object
    code*: int
    body*: string

  Requester* = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.}

proc doRequest(client: HttpClient; meth: HttpMethod; url, body: string;
    headers: HttpHeaders): HttpResult =
  let resp = client.request(url, httpMethod = meth, body = body, headers = headers)
  HttpResult(code: resp.code.int, body: resp.body)

proc newTlsContext(caFile: string): SslContext =
  if caFile.len > 0:
    newContext(verifyMode = CVerifyPeer, caFile = caFile)
  else:
    newContext(verifyMode = CVerifyPeer)

proc newHarborRequester*(username, password, caFile: string;
    timeoutMs: int): Requester =
  let ctx = newTlsContext(caFile)
  var client = newHttpClient(sslContext = ctx, timeout = timeoutMs)
  let auth =
    if username.len > 0 and password.len > 0:
      "Basic " & encode(username & ":" & password)
    else:
      ""
  result = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    {.cast(gcsafe).}:
      var h = newHttpHeaders()
      h["Accept"] = "application/json"
      if body.len > 0:
        h["Content-Type"] = "application/json"
      if auth.len > 0:
        h["Authorization"] = auth
      try:
        return doRequest(client, meth, url, body, h)
      except CatchableError:
        # The server may have closed an idle connection: connect again, once.
        client.close()
        client = newHttpClient(sslContext = ctx, timeout = timeoutMs)
        return doRequest(client, meth, url, body, h)

proc newKubeRequester*(tokenFile, caFile: string; timeoutMs: int): Requester =
  ## The token is read again for every request: a bound token is rotated.
  ## An empty `tokenFile` sends no token (for `kubectl proxy` in development).
  let ctx = newTlsContext(caFile)
  var client = newHttpClient(sslContext = ctx, timeout = timeoutMs)
  result = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    {.cast(gcsafe).}:
      var h = newHttpHeaders()
      h["Accept"] = "application/json"
      if tokenFile.len > 0:
        h["Authorization"] = "Bearer " & readFile(tokenFile).strip()
      try:
        return doRequest(client, meth, url, body, h)
      except CatchableError:
        client.close()
        client = newHttpClient(sslContext = ctx, timeout = timeoutMs)
        return doRequest(client, meth, url, body, h)
