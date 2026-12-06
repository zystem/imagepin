## HTTP transport to Harbor. The rest of the program only sees `Requester`
## (the `Transport` of kubeclient), so the tests can put a fake in its place.
## The Kubernetes side is in kubeclient.

import std/[httpclient, net, base64]
import kubeclient/types
export types

type
  Requester* = Transport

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
  ## Every request has a connection of its own. A connection that is kept
  ## meets the idle time or the request limit of Harbor's proxy, and then
  ## Nim 2.2's `std/net` `send` loops for ever when it writes the body of a
  ## request (the tag to add) to the closed socket; fixed in Nim 2.4.
  let ctx = newTlsContext(caFile)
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
      for attempt in 1 .. 2:   # a failed request is sent once more
        let client = newHttpClient(sslContext = ctx, timeout = timeoutMs)
        try:
          return doRequest(client, meth, url, body, h)
        except CatchableError:
          if attempt == 2:
            raise
        finally:
          client.close()
