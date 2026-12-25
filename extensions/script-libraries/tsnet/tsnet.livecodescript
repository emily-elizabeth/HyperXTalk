script "com.hyperxtalk.library.tsnet"
/*
tsNet's handlers, carried out by hxtNet (com.hyperxtalk.library.net), so that
scripts written for tsNet run without it.

Installed as an extension it loads itself.  As a file on its own:

   load extension from file ".../com.hyperxtalk.library.net/module.lcm"
   start using stack ".../tsnet.hyperxtalkscript"

Covered: every tsNet transfer handler, blocking and not, for HTTP, HTTPS,
FTP, FTPS, SFTP (where the system's libcurl has it) and SMTP; the callback
and its four parameters; tsNetRetrData, tsNetRetrHeaders,
tsNetRetrSentHeaders, tsNetRetrError, tsNetGetStatus, tsNetCloseConn; the
status callback; the settings array; and the settings for all transfers
(timeouts, proxy, certificates, redirects, FTP).

One thing is stricter than tsNet.  tsNet connects to any SFTP server unless
the "ssh_host_public_key" setting gives a fingerprint.  Here, as for the Net
library's own handlers, a server is trusted the first time it is met and its
key recorded (in .hxtnet/known_hosts in the home folder); after that a
server at the same address with another key is refused.  Two settings that
are not part of tsNet change this for a transfer: "host_key_check"
("firstUse", "strict" or "off") and "known_hosts_file".  For all transfers,

   tsNetVerifySSHHostKey false

connects to any server, as tsNet does.  It is not part of tsNet either.

Not covered: tsNetSetDebugCallback and tsNetGenerateKey (accepted, do
nothing), the "max_recv_speed", "max_send_speed", "proxy_http_10" and
"trace" settings, and tsNetSSLNoRevoke.
*/

on extensionInitialize
   if the target is not me then pass extensionInitialize
   insert the script of me into back
   if the environment contains "development" then
      set the _ideoverride of me to true
   end if
end extensionInitialize

on extensionFinalize
   if the target is not me then pass extensionFinalize
   remove the script of me from back
end extensionFinalize

/**
Title: tsNet Compatibility Library

Author: Stam Kapetanakis

Type: library

Version: 0.3.5

Description:
A compatibility layer, purely for existing projects written for the tsNet
external. It offers tsNet's handlers (tsNetGet, tsNetPostSync and the rest),
carried out by the hxtNet library (com.hyperxtalk.library.net), so that such a
project runs without being rewritten. It needs the hxtNet library to be loaded.

It is not meant for new work. In new code use the hxtNet library's own hxtNet
handlers, such as hxtNetGet and hxtNetSend, which this layer calls.

Transfers that call back take a connection id of your choosing and return
empty, or an error that starts "tsneterr:". When the transfer ends, the
callback is sent to the object whose script started it:

```
   on mouseUp
      get tsNetGet("page", "https://example.com/", empty, "pageDone")
   end mouseUp

   on pageDone pConnectionID, pStatusCode, pBytes, pCurlCode
      local tError
      if pCurlCode is not 0 then
         answer tsNetRetrError(pConnectionID)
      else
         put tsNetRetrData(pConnectionID, tError) into field "Page"
      end if
      tsNetCloseConn pConnectionID
   end pageDone
```

Transfers whose names end in Sync wait for the answer and return it. No
messages are handled while they wait.

A URL may be for HTTP, HTTPS, FTP, FTPS, SFTP or SCP, or for a mail server
(a URL starting "smtp" or "smtps").

It covers every tsNet transfer handler, blocking and not; the callback and
its four parameters; tsNetRetrData, tsNetRetrHeaders, tsNetRetrSentHeaders,
tsNetRetrError, tsNetGetStatus and tsNetCloseConn; the status callback; the
settings array; and the settings for all transfers.

It differs from tsNet in how SFTP and SCP servers are trusted. A server is
trusted the first time it is met and its key recorded (in .hxtnet/known_hosts in the home folder); after
that a server at the same address with another key is refused. See
tsNetVerifySSHHostKey. Error texts differ too. They start "tsneterr: (N)"
with libcurl's number, and the words after it are libcurl's own.

A few things are not covered. tsNetSetDebugCallback, tsNetGenerateKey,
tsNetSSLNoRevoke and tsNetLibUrlReuseConnection are accepted and do nothing, and the settings
"max_recv_speed", "max_send_speed", "proxy_http_10" and "trace" are ignored.

The settings array (pSettings) of a transfer may have these keys:
"username", "password", "user_agent", "referer", "cookies", "cookie_file",
"cookie_jar", "cookie_list", "junk_session_cookies", "byte_range",
"resume_from", "max_file_size", "fail_on_http_error", "if_mod_since",
"if_unmod_since", "ignore_content_length", "transfer_encoding",
"expect100_timeout", "trust_location_auth", "dont_modify_path",
"save_sent_headers", "no_reuse", "no_transfer", "interface",
"local_port_start", "local_port_range", "resolve_hosts",
"enable_tcp_keepalive", "keepalive_idle", "keepalive_interval",
"proxy_headers", "tunnel_http_proxy", "ssl_ciphers", "pre_commands",
"post_commands", "use_ascii_transfer", "use_pret", "disable_eprt",
"disable_epsv", "skip_pasv_ip", "ftp_filemethod", "ftp_ssl_ccc",
"ftp_user_alt", "ssh_private_key", "ssh_passphrase" and
"ssh_host_public_key" (the server's MD5 fingerprint). These are not part
of tsNet: "host_key_sha256", "host_key_check" ("firstUse", "strict" or
"off"), "known_hosts_file", and "tls_min" and "tls_max" ("1.2" or "1.3").
*/

local sConn          -- what is known of each connection, by tsNet's id
local sByRequest     -- tsNet's id for each hxtNet request id
local sStatusMessage, sStatusTarget
local sTimeouts, sVerify, sRedirect, sProxy, sCABundle
local sCreateDirs, sFTPPort, sListNames, sSuppressConnect, sVerifyHostKey
local sNames

constant kTimeoutDefaults = "60,0,300000,60000,30,1000"

--------------------------------------------------------------------------------
-- Starting up and settings for all transfers

/**
Summary: Checks that the hxtNet library is loaded.

The result: Empty in the result, or an error that starts "tsneterr:".
*/
command tsNetInit
   try
      get hxtNetVersion()
   catch tError
      return "tsneterr: the hxtNet library (com.hyperxtalk.library.net) is not loaded"
   end try
   return empty
end tsNetInit

/**
Summary: Cancels every transfer that is under way and forgets all connections.
*/
command tsNetClose
   local tId
   repeat for each key tId in sConn
      if sConn[tId]["request"] is not empty then
         get hxtNetCancel(sConn[tId]["request"])
      end if
   end repeat
   put empty into sConn
   put empty into sByRequest
   return empty
end tsNetClose

/**
Summary: Names the library that carries out the transfers and its libcurl.

Returns: A text such as "hxtNet (libcurl/8.23.0 ...)".
*/
function tsNetVersion
   return "hxtNet (" & hxtNetVersion() & ")"
end tsNetVersion

/**
Summary: Reports whether the blocking handlers are unavailable.

Returns: False: the handlers whose names end in Sync are always available.
*/
function tsNetIsSyncBlocked
   return false
end tsNetIsSyncBlocked

/**
Summary: Sets the time limits for all transfers.

Parameters:
pDnsCacheTimeout: Seconds for which a looked-up host name is remembered.
pRequestTimeoutMS: Milliseconds a whole transfer may take; 0 for no limit.
pConnectTimeoutMS: Milliseconds allowed for connecting.
pAcceptTimeoutMS: Milliseconds to wait for an FTP server to connect back in active mode.
pLowSpeedTime: Seconds a transfer may stay slower than pLowSpeedLimit before it is stopped; 0 for no limit.
pLowSpeedLimit: The speed, in bytes a second, below which a transfer counts as stalled.
*/
command tsNetSetTimeouts pDnsCacheTimeout, pRequestTimeoutMS, pConnectTimeoutMS, pAcceptTimeoutMS, pLowSpeedTime, pLowSpeedLimit
   put pDnsCacheTimeout & comma & pRequestTimeoutMS & comma & pConnectTimeoutMS & comma & pAcceptTimeoutMS \
         & comma & pLowSpeedTime & comma & pLowSpeedLimit into sTimeouts
end tsNetSetTimeouts

/**
Summary: Gives the time limits for all transfers.

Returns: Six items, in the order of the parameters of tsNetSetTimeouts.
*/
function tsNetGetTimeouts
   if sTimeouts is empty then return kTimeoutDefaults
   return sTimeouts
end tsNetGetTimeouts

/**
Summary: Sets a proxy for all transfers.

Parameters:
pProxyURL: The proxy, for example "http://proxy.example.com:8080", or empty for none.
pNoProxy: Hosts to reach directly, separated by commas.
pUsername: The name to give the proxy, or empty.
pPassword: The password to give the proxy, or empty.
*/
command tsNetSetProxy pProxyURL, pNoProxy, pUsername, pPassword
   put pProxyURL into sProxy["proxy"]
   put pNoProxy into sProxy["noProxy"]
   put pUsername into sProxy["proxyUsername"]
   put pPassword into sProxy["proxyPassword"]
end tsNetSetProxy

/**
Summary: Sets the file of certificate authorities that HTTPS and FTPS servers are checked against.

Parameters:
pCAFile: The path of a PEM file, or empty for the usual list.
*/
command tsNetCABundle pCAFile
   put pCAFile into sCABundle
end tsNetCABundle

/**
Summary: Turns the checking of server certificates on or off for all transfers.

Parameters:
pEnable: False to accept any certificate. Do this only for testing.
*/
command tsNetVerifySSLPeer pEnable
   put pEnable into sVerify
end tsNetVerifySSLPeer

-- Not part of tsNet: false has SFTP connect to any server, as tsNet does.
/**
Summary: Turns the checking of SFTP and SCP servers' keys on or off for all transfers.

Parameters:
pEnable: False to connect to any server, as tsNet does.

Description:
Not part of tsNet. By default a server is trusted the first time it is met and held to its key after that.
*/
command tsNetVerifySSHHostKey pEnable
   put pEnable into sVerifyHostKey
end tsNetVerifySSHHostKey

/**
Summary: Says whether HTTP redirects are followed.

Parameters:
pEnable: True to follow redirects, false to return them.
*/
command tsNetRedirEnable pEnable
   put pEnable into sRedirect
end tsNetRedirEnable

/**
Summary: Says whether an upload makes the folders of its path that are missing.

Parameters:
pEnable: True or false.
*/
command tsNetCreateMissingDirs pEnable
   put pEnable into sCreateDirs
end tsNetCreateMissingDirs

/**
Summary: Has FTP use active mode.

Parameters:
pPort: What to tell the server to connect back to: an address, an interface name or "-" for the default; empty for passive mode.
*/
command tsNetSetFTPPort pPort
   put pPort into sFTPPort
end tsNetSetFTPPort

/**
Summary: Says whether a folder listing gives names alone.

Parameters:
pEnable: True for names alone, false for the full listing.
*/
command tsNetSetDirNLST pEnable
   put pEnable into sListNames
end tsNetSetDirNLST

/**
Summary: Says whether a proxy's reply to CONNECT is left out of the response headers.

Parameters:
pEnable: True or false.
*/
command tsNetSuppressConnectHeaders pEnable
   put pEnable into sSuppressConnect
end tsNetSuppressConnectHeaders

-- Accepted so that scripts which call them run; they change nothing.
/**
Summary: Accepted so that scripts which call it run. It changes nothing.

Parameters:
pEnable: True or false.
*/
command tsNetSSLNoRevoke pEnable
end tsNetSSLNoRevoke

/**
Summary: Accepted so that scripts which call it run. It changes nothing.

Parameters:
pEnable: True or false.
*/
command tsNetLibUrlReuseConnection pEnable
end tsNetLibUrlReuseConnection

/**
Summary: Accepted so that scripts which call it run. No debug messages are sent.

Parameters:
pCallback: Ignored.
*/
command tsNetSetDebugCallback pCallback
end tsNetSetDebugCallback

/**
Summary: Not supported.

Returns: "tsneterr: not supported".
*/
function tsNetGenerateKey
   return "tsneterr: not supported"
end tsNetGenerateKey

/**
Summary: Names a message to be sent as transfers progress.

Parameters:
pCallback: The message, or empty for none. It is sent to the calling object with the connection id, the state ("requested", "contacted", "uploading", "loading", "uploaded", "downloaded", "timeout", "error" or "cancelled"), the bytes received, the bytes expected, the bytes sent and the bytes to send.
*/
command tsNetSetStatusCallback pCallback
   put pCallback into sStatusMessage
   put tsnCaller() into sStatusTarget
end tsNetSetStatusCallback

--------------------------------------------------------------------------------
-- What became of a transfer

/**
Summary: Gives the state of a transfer.

Parameters:
pConnectionID: The connection id.

Returns: The state, the bytes received, the bytes expected, the bytes sent and the bytes to send, as five words; or an error that starts "tsneterr:".
*/
function tsNetGetStatus pConnectionID
   if sConn[pConnectionID] is not an array then return tsnUnknown()
   return sConn[pConnectionID]["state"] && sConn[pConnectionID]["received"] && sConn[pConnectionID]["expected"] \
         && sConn[pConnectionID]["sent"] && sConn[pConnectionID]["toSend"]
end tsNetGetStatus

/**
Summary: Gives the error of a transfer that has ended.

Parameters:
pConnectionID: The connection id.

Returns: Empty if the transfer worked, otherwise "tsneterr: (N)" and libcurl's words for the error.
*/
function tsNetRetrError pConnectionID
   if sConn[pConnectionID] is not an array then return tsnUnknown()
   return sConn[pConnectionID]["error"]
end tsNetRetrError

/**
Summary: Gives the data a transfer received.

Parameters:
pConnectionID: The connection id.
rError: Receives an error if the connection id is not known, and is otherwise empty.

Returns: The data, as binary.
*/
function tsNetRetrData pConnectionID, @rError
   put empty into rError
   if sConn[pConnectionID] is not an array then
      put tsnUnknown() into rError
      return empty
   end if
   return sConn[pConnectionID]["data"]
end tsNetRetrData

/**
Summary: Gives the response headers of a transfer.

Parameters:
pConnectionID: The connection id.
rError: Receives an error if the connection id is not known, and is otherwise empty.

Returns: The headers (for FTP and SMTP, the server's replies).
*/
function tsNetRetrHeaders pConnectionID, @rError
   put empty into rError
   if sConn[pConnectionID] is not an array then
      put tsnUnknown() into rError
      return empty
   end if
   return sConn[pConnectionID]["headers"]
end tsNetRetrHeaders

/**
Summary: Gives the request headers a transfer sent, if it had the "save_sent_headers" setting.

Parameters:
pConnectionID: The connection id.
rError: Receives an error if the connection id is not known, and is otherwise empty.

Returns: The headers that were sent.
*/
function tsNetRetrSentHeaders pConnectionID, @rError
   put empty into rError
   if sConn[pConnectionID] is not an array then
      put tsnUnknown() into rError
      return empty
   end if
   return sConn[pConnectionID]["sentHeaders"]
end tsNetRetrSentHeaders

/**
Summary: Forgets a connection, and cancels its transfer if it is still under way.

Parameters:
pConnectionID: The connection id.

The result: Empty in the result, or an error that starts "tsneterr:".

Description:
Call it when a transfer's data has been read: the data is kept until then.
*/
command tsNetCloseConn pConnectionID
   if sConn[pConnectionID] is not an array then return tsnUnknown()
   if sConn[pConnectionID]["request"] is not empty then
      -- still under way: abandon it, and say so to the status callback
      get hxtNetCancel(sConn[pConnectionID]["request"])
      delete variable sByRequest[sConn[pConnectionID]["request"]]
      put "cancelled" into sConn[pConnectionID]["state"]
      tsnTellStatus pConnectionID
   end if
   delete variable sConn[pConnectionID]
   return empty
end tsNetCloseConn

--------------------------------------------------------------------------------
-- Transfers that call back

/**
Summary: Downloads a URL without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.

Description:
Read what was received with tsNetRetrData in the callback. A URL that ends in "/" on an FTP or SFTP server gives a listing of the folder.
*/
function tsNetGet pConnectionID, pURL, pHeaders, pCallback, pSettings
   local tRequest
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetGet

/**
Summary: Downloads a URL into a file without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pFile: The path of the file to write.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetGetFile pConnectionID, pFile, pURL, pHeaders, pCallback, pSettings
   local tRequest
   put pFile into tRequest["file"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetGetFile

/**
Summary: Asks for the headers of a URL without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetHead pConnectionID, pURL, pHeaders, pCallback, pSettings
   local tRequest
   put "HEAD" into tRequest["method"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetHead

/**
Summary: Posts data to a URL without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pPostData: The data to post.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetPost pConnectionID, pURL, pHeaders, pPostData, pCallback, pSettings
   local tRequest
   put "POST" into tRequest["method"]
   put pPostData into tRequest["body"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetPost

/**
Summary: Uploads data to a URL without waiting (PUT over HTTP).

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pData: The data to send.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetUpload pConnectionID, pURL, pHeaders, pCallback, pData, pSettings
   local tRequest
   put "PUT" into tRequest["method"]
   put pData into tRequest["body"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetUpload

/**
Summary: Uploads a file to a URL without waiting (PUT over HTTP).

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pFile: The path of the file to upload.
pURL: The URL.
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetUploadFile pConnectionID, pFile, pURL, pHeaders, pCallback, pSettings
   local tRequest
   put "PUT" into tRequest["method"]
   put pFile into tRequest["uploadFile"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetUploadFile

/**
Summary: Makes a request with a method of your choosing, without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetCustom pConnectionID, pURL, pRequest, pHeaders, pCallback, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetCustom

/**
Summary: Sends data with a method of your choosing, without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pData: The data to send.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetCustomUpload pConnectionID, pURL, pRequest, pHeaders, pCallback, pData, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   put pData into tRequest["body"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetCustomUpload

/**
Summary: Sends a file with a method of your choosing, without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pFile: The path of the file to send.
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
pHeaders: Request headers, one "Name: value" per line, or empty.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetCustomUploadFile pConnectionID, pFile, pURL, pRequest, pHeaders, pCallback, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   put pFile into tRequest["uploadFile"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, pHeaders, pCallback, pSettings, tRequest)
end tsNetCustomUploadFile

/**
Summary: Has an FTP or SFTP server carry out commands, without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The URL.
pCommand: The commands for the server, one per line.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.

Description:
The server's replies are what tsNetRetrData gives in the callback.
*/
function tsNetSendCmd pConnectionID, pURL, pCommand, pCallback, pSettings
   local tRequest
   put pCommand into tRequest["commands"]
   put true into tRequest["noTransfer"]
   put true into tRequest["repliesAreData"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, empty, pCallback, pSettings, tRequest)
end tsNetSendCmd

/**
Summary: Sends a mail message without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pURL: The mail server, for example "smtp://mail.example.com:587".
pFrom: The sender's address.
pRcpt: The recipients' addresses, one per line.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pData: The message: its headers, an empty line, then its text.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetSmtp pConnectionID, pURL, pFrom, pRcpt, pCallback, pData, pSettings
   local tRequest
   put pFrom into tRequest["mailFrom"]
   put pRcpt into tRequest["mailTo"]
   put pData into tRequest["body"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, empty, pCallback, pSettings, tRequest)
end tsNetSmtp

/**
Summary: Sends a mail message that is in a file, without waiting.

Parameters:
pConnectionID: A name of your choosing for the transfer. It must not be in use by another.
pFile: The path of a file holding the message: its headers, an empty line, then its text.
pURL: The mail server, for example "smtp://mail.example.com:587".
pFrom: The sender's address.
pRcpt: The recipients' addresses, one per line.
pCallback: The message to send to the calling object when the transfer ends, with the connection id, the status code, the number of bytes transferred and libcurl's result code (0 if the transfer worked).
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: Empty, or an error that starts "tsneterr:" if the transfer could not be started.
*/
function tsNetSmtpFile pConnectionID, pFile, pURL, pFrom, pRcpt, pCallback, pSettings
   local tRequest
   put pFrom into tRequest["mailFrom"]
   put pRcpt into tRequest["mailTo"]
   put pFile into tRequest["uploadFile"]
   return tsnStart(tsnCaller(), pConnectionID, pURL, empty, pCallback, pSettings, tRequest)
end tsNetSmtpFile

--------------------------------------------------------------------------------
-- Transfers that wait

/**
Summary: Downloads a URL and waits for it.

Parameters:
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetGetSync pURL, @xHeaders, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetGetSync

/**
Summary: Downloads a URL into a file and waits for it.

Parameters:
pFile: The path of the file to write.
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The status code, or an error that starts "tsneterr:".
*/
function tsNetGetFileSync pFile, pURL, @xHeaders, @rOutHeaders, @rBytes, pSettings
   local tRequest, tResult
   put pFile into tRequest["file"]
   get tsnRun(pURL, xHeaders, rOutHeaders, tResult, rBytes, pSettings, tRequest)
   return tResult
end tsNetGetFileSync

/**
Summary: Asks for the headers of a URL and waits for them.

Parameters:
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The response headers.
*/
function tsNetHeadSync pURL, @xHeaders, @rResult, @rBytes, pSettings
   local tRequest, tHeaders
   put "HEAD" into tRequest["method"]
   get tsnRun(pURL, xHeaders, tHeaders, rResult, rBytes, pSettings, tRequest)
   return tHeaders
end tsNetHeadSync

/**
Summary: Posts data to a URL and waits for the answer.

Parameters:
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
pPostData: The data to post.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetPostSync pURL, @xHeaders, pPostData, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put "POST" into tRequest["method"]
   put pPostData into tRequest["body"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetPostSync

/**
Summary: Uploads data to a URL and waits (PUT over HTTP).

Parameters:
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
pData: The data to send.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetUploadSync pURL, @xHeaders, pData, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put "PUT" into tRequest["method"]
   put pData into tRequest["body"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetUploadSync

/**
Summary: Uploads a file to a URL and waits (PUT over HTTP).

Parameters:
pFile: The path of the file to upload.
pURL: The URL.
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetUploadFileSync pFile, pURL, @xHeaders, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put "PUT" into tRequest["method"]
   put pFile into tRequest["uploadFile"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetUploadFileSync

/**
Summary: Makes a request with a method of your choosing and waits for the answer.

Parameters:
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetCustomSync pURL, pRequest, @xHeaders, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetCustomSync

/**
Summary: Sends data with a method of your choosing and waits for the answer.

Parameters:
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
pData: The data to send.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetCustomUploadSync pURL, pRequest, @xHeaders, pData, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   put pData into tRequest["body"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetCustomUploadSync

/**
Summary: Sends a file with a method of your choosing and waits for the answer.

Parameters:
pFile: The path of the file to send.
pURL: The URL.
pRequest: The request method or command, for example "DELETE" or "PATCH".
xHeaders: Request headers, one "Name: value" per line, or empty. With the "save_sent_headers" setting, the headers that were sent are put here.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The data received, as binary.
*/
function tsNetCustomUploadFileSync pFile, pURL, pRequest, @xHeaders, @rOutHeaders, @rResult, @rBytes, pSettings
   local tRequest
   put pRequest into tRequest["method"]
   put pFile into tRequest["uploadFile"]
   return tsnRun(pURL, xHeaders, rOutHeaders, rResult, rBytes, pSettings, tRequest)
end tsNetCustomUploadFileSync

/**
Summary: Has an FTP or SFTP server carry out commands and waits.

Parameters:
pURL: The URL.
pCommand: The commands for the server, one per line.
rResult: Receives the status code, or an error that starts "tsneterr:".
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The server's replies.
*/
function tsNetSendCmdSync pURL, pCommand, @rResult, @rBytes, pSettings
   local tRequest, tSent, tReplies
   put pCommand into tRequest["commands"]
   put true into tRequest["noTransfer"]
   get tsnRun(pURL, tSent, tReplies, rResult, rBytes, pSettings, tRequest)
   return tReplies
end tsNetSendCmdSync

/**
Summary: Sends a mail message and waits.

Parameters:
pURL: The mail server, for example "smtp://mail.example.com:587".
pFrom: The sender's address.
pRcpt: The recipients' addresses, one per line.
pData: The message: its headers, an empty line, then its text.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The status code, or an error that starts "tsneterr:".
*/
function tsNetSmtpSync pURL, pFrom, pRcpt, pData, @rOutHeaders, @rBytes, pSettings
   local tRequest, tSent, tResult
   put pFrom into tRequest["mailFrom"]
   put pRcpt into tRequest["mailTo"]
   put pData into tRequest["body"]
   get tsnRun(pURL, tSent, rOutHeaders, tResult, rBytes, pSettings, tRequest)
   return tResult
end tsNetSmtpSync

/**
Summary: Sends a mail message that is in a file and waits.

Parameters:
pFile: The path of a file holding the message: its headers, an empty line, then its text.
pURL: The mail server, for example "smtp://mail.example.com:587".
pFrom: The sender's address.
pRcpt: The recipients' addresses, one per line.
rOutHeaders: Receives the response headers (for FTP and SMTP, the server's replies).
rBytes: Receives the number of bytes transferred.
pSettings: An array of settings for this transfer, or empty. The library's description lists the keys.

Returns: The status code, or an error that starts "tsneterr:".
*/
function tsNetSmtpFileSync pFile, pURL, pFrom, pRcpt, @rOutHeaders, @rBytes, pSettings
   local tRequest, tSent, tResult
   put pFrom into tRequest["mailFrom"]
   put pRcpt into tRequest["mailTo"]
   put pFile into tRequest["uploadFile"]
   get tsnRun(pURL, tSent, rOutHeaders, tResult, rBytes, pSettings, tRequest)
   return tResult
end tsNetSmtpFileSync

--------------------------------------------------------------------------------
-- The workings

private function tsnUnknown
   return "tsneterr: Connection ID not found"
end tsnUnknown

-- The object whose script called the tsNet handler that called this.  A
-- line of the executionContexts is "object,handler,line", with the
-- behaviour as a fourth item when the handler is in one.
private function tsnCaller
   local tLine
   put line -3 of the executionContexts into tLine
   if item -1 of tLine is not an integer then delete item -1 of tLine
   delete item -2 to -1 of tLine
   return tLine
end tsnCaller

-- tsNet's name for each setting, and hxtNet's.
private function tsnName pName
   if sNames is not an array then
      local tPair
      repeat for each item tPair in "byte_range range,cookie_file cookieFile,cookie_jar cookieJar,cookie_list cookieList," & \
            "cookies cookies,disable_eprt disableEPRT,disable_epsv disableEPSV,dont_modify_path pathAsIs," & \
            "enable_tcp_keepalive tcpKeepAlive,expect100_timeout expect100Timeout,fail_on_http_error failOnHTTPError," & \
            "ftp_filemethod ftpFileMethod,ftp_ssl_ccc ftpClearCommands,ftp_user_alt ftpAlternativeUser," & \
            "if_mod_since ifModifiedSince,if_unmod_since ifUnmodifiedSince,ignore_content_length ignoreContentLength," & \
            "interface interface,junk_session_cookies sessionCookies,keepalive_idle tcpKeepIdle," & \
            "keepalive_interval tcpKeepInterval,local_port_range localPortRange,local_port_start localPort," & \
            "max_file_size maxFileSize,no_reuse noReuse,no_transfer noTransfer,password password," & \
            "post_commands commandsAfter,pre_commands commands,proxy_headers proxyHeaders,referer referer," & \
            "resolve_hosts resolve,resume_from resumeFrom,save_sent_headers sentHeaders,skip_pasv_ip skipPasvIP," & \
            "ssh_host_public_key hostKeyMD5,host_key_sha256 hostKeySHA256,tls_min tlsMin,tls_max tlsMax,ssh_passphrase keyPassphrase,ssh_private_key privateKeyFile," & \
            "ssl_ciphers sslCiphers,transfer_encoding transferEncoding,trust_location_auth unrestrictedAuth," & \
            "tunnel_http_proxy proxyTunnel,use_ascii_transfer ascii,use_pret usePret,user_agent userAgent," & \
            "username username,host_key_check hostKeyCheck,known_hosts_file knownHostsFile"
         put word 2 of tPair into sNames[word 1 of tPair]
      end repeat
   end if
   return sNames[pName]
end tsnName

-- Fills in a request for hxtNet from what the tsNet handler was given and
-- the settings for all transfers.
private command tsnBuild @xRequest, pURL, pHeaders, pSettings
   local tKey, tName, tRedirects
   put pURL into xRequest["url"]
   put pHeaders into xRequest["headers"]

   if sTimeouts is not empty then
      put item 2 of sTimeouts / 1000 into xRequest["timeout"]
      put item 3 of sTimeouts / 1000 into xRequest["connectTimeout"]
      put item 5 of sTimeouts into xRequest["stallTimeout"]
      if item 5 of sTimeouts > 0 and item 6 of sTimeouts > 0 then
         put item 6 of sTimeouts into xRequest["lowSpeedLimit"]
      end if
      put item 1 of sTimeouts into xRequest["dnsCacheTimeout"]
      put item 4 of sTimeouts into xRequest["acceptTimeout"]
   end if
   if sVerify is not empty then put sVerify into xRequest["verifyCertificates"]
   if sRedirect is not empty then put sRedirect into xRequest["followRedirects"]
   if sCABundle is not empty then put sCABundle into xRequest["certificateFile"]
   if sProxy["proxy"] is not empty then
      repeat for each key tKey in sProxy
         put sProxy[tKey] into xRequest[tKey]
      end repeat
   end if
   if sCreateDirs is true then put true into xRequest["createDirs"]
   if sFTPPort is not empty then put sFTPPort into xRequest["activePort"]
   if sListNames is true then put true into xRequest["listNames"]
   if sSuppressConnect is true then put true into xRequest["suppressConnectHeaders"]

   put 0 into tRedirects
   repeat for each key tKey in pSettings
      put tsnName(tKey) into tName
      if tName is not empty then
         put pSettings[tKey] into xRequest[tName]
         next repeat
      end if
      if pSettings[tKey] is not true then next repeat
      switch tKey
         case "force_basic_auth"
            put "basic" into xRequest["httpAuth"]
            break
         case "force_digest_auth"
            put "digest" into xRequest["httpAuth"]
            break
         case "proxy_auth_basic"
            put "basic" into xRequest["proxyAuth"]
            break
         case "proxy_auth_digest"
            put "digest" into xRequest["proxyAuth"]
            break
         case "post_on_301"
            add 1 to tRedirects
            break
         case "post_on_302"
            add 2 to tRedirects
            break
         case "post_on_303"
            add 4 to tRedirects
            break
         case "use_ssl"
            put "all" into xRequest["useTLS"]
            break
         case "use_ssl_control"
            if xRequest["useTLS"] is empty then put "control" into xRequest["useTLS"]
            break
         case "try_ssl"
            if xRequest["useTLS"] is empty then put "try" into xRequest["useTLS"]
            break
         case "replace_lf_crlf"
            if xRequest["body"] is not empty then
               replace crlf with lf in xRequest["body"]
               replace lf with crlf in xRequest["body"]
            end if
            break
      end switch
   end repeat
   if tRedirects > 0 then put tRedirects into xRequest["postRedirect"]
   -- SFTP servers are checked as the hxtNet library checks them (see the top
   -- of this script) unless tsNetVerifySSHHostKey false said otherwise.
   if sVerifyHostKey is false and xRequest["hostKeyCheck"] is empty then put "off" into xRequest["hostKeyCheck"]
end tsnBuild

-- How many bytes a request will send.
private function tsnUploadSize pRequest
   if pRequest["uploadFile"] is not empty then
      if there is a file pRequest["uploadFile"] then
         return the number of bytes in url ("binfile:" & pRequest["uploadFile"])
      end if
      return 0
   end if
   return the number of bytes in pRequest["body"]
end tsnUploadSize

private function tsnError pCode, pMessage
   return "tsneterr: (" & pCode & ")" && pMessage
end tsnError

private function tsnStart pCaller, pConnectionID, pURL, pHeaders, pCallback, pSettings, pRequest
   local tRequest, tId, tRepliesAreData
   if pConnectionID is empty then return "tsneterr: Connection ID missing"
   if sConn[pConnectionID] is an array then return "tsneterr: Connection ID already in use"
   put pRequest into tRequest
   put tRequest["repliesAreData"] is true into tRepliesAreData
   delete variable tRequest["repliesAreData"]
   tsnBuild tRequest, pURL, pHeaders, pSettings
   put "tsnDone" into tRequest["callback"]
   put "tsnProgress" into tRequest["progress"]
   try
      put hxtNetSend(tRequest) into tId
   catch tError
      return "tsneterr:" && tsnPlain(tError)
   end try

   put tId into sConn[pConnectionID]["request"]
   put pCallback into sConn[pConnectionID]["callback"]
   put pCaller into sConn[pConnectionID]["target"]
   put tRepliesAreData into sConn[pConnectionID]["repliesAreData"]
   put tsnUploadSize(tRequest) into sConn[pConnectionID]["toSend"]
   put (sConn[pConnectionID]["toSend"] > 0 and tRequest["method"] is not "POST") into sConn[pConnectionID]["upload"]
   put 0 into sConn[pConnectionID]["received"]
   put 0 into sConn[pConnectionID]["expected"]
   put 0 into sConn[pConnectionID]["sent"]
   put "requested" into sConn[pConnectionID]["state"]
   put pConnectionID into sByRequest[tId]
   return empty
end tsnStart

-- The message of an error thrown by the hxtNet library, without the lines the
-- engine adds to it.
private function tsnPlain pError
   local tLine
   repeat for each line tLine in pError
      if tLine contains "net:" then return char offset("net:", tLine) + 5 to -1 of tLine
   end repeat
   return line 1 of pError
end tsnPlain

on tsnProgress pId, pReceived, pExpected, pSent, pToSend
   local tConn
   put sByRequest[pId] into tConn
   if tConn is empty then exit tsnProgress
   put max(0, pReceived) into sConn[tConn]["received"]
   put max(0, pExpected) into sConn[tConn]["expected"]
   put max(0, pSent) into sConn[tConn]["sent"]
   if pToSend > 0 then put pToSend into sConn[tConn]["toSend"]
   if sConn[tConn]["upload"] and pSent < sConn[tConn]["toSend"] then
      put "uploading" into sConn[tConn]["state"]
   else if pReceived > 0 then
      put "loading" into sConn[tConn]["state"]
   else if pSent > 0 then
      put "contacted" into sConn[tConn]["state"]
   end if
   tsnTellStatus tConn
end tsnProgress

on tsnDone pId, pStatus, pHeaders, pBody, pError, pInfo
   local tConn, tCode, tBytes
   put sByRequest[pId] into tConn
   if tConn is empty then exit tsnDone
   delete variable sByRequest[pId]
   put empty into sConn[tConn]["request"]

   put 0 into tCode
   if pInfo["curlCode"] is not empty then put pInfo["curlCode"] into tCode
   put pHeaders into sConn[tConn]["headers"]
   put pInfo["sentHeaders"] into sConn[tConn]["sentHeaders"]
   if sConn[tConn]["repliesAreData"] then
      put pHeaders into sConn[tConn]["data"]
   else
      put pBody into sConn[tConn]["data"]
   end if
   put empty into sConn[tConn]["error"]
   if tCode is not 0 then put tsnError(tCode, pError) into sConn[tConn]["error"]

   if tCode is 28 then
      put "timeout" into sConn[tConn]["state"]
   else if tCode is not 0 then
      put "error" into sConn[tConn]["state"]
   else if sConn[tConn]["upload"] then
      put "uploaded" into sConn[tConn]["state"]
   else
      put "downloaded" into sConn[tConn]["state"]
   end if

   if sConn[tConn]["upload"] then
      put sConn[tConn]["sent"] into tBytes
      if tCode is 0 then put sConn[tConn]["toSend"] into tBytes
      put tBytes into sConn[tConn]["sent"]
   else
      put the number of bytes in pBody into tBytes
      if pInfo["file"] is not empty then put max(tBytes, sConn[tConn]["received"]) into tBytes
      put tBytes into sConn[tConn]["received"]
   end if
   tsnTellStatus tConn

   local tCallback, tTarget
   put sConn[tConn]["callback"] into tCallback
   put sConn[tConn]["target"] into tTarget
   if tCallback is not empty and exists(tTarget) then
      dispatch tCallback to tTarget with tConn, pStatus, tBytes, tCode
   end if
end tsnDone

-- Sends the status message, to the object that asked for it and, if that
-- does not handle it, to the current card.
private command tsnTellStatus pConn
   if sStatusMessage is empty then exit tsnTellStatus
   local tHandled
   put "unhandled" into tHandled
   if sStatusTarget is not empty and exists(sStatusTarget) then
      dispatch sStatusMessage to sStatusTarget with pConn, sConn[pConn]["state"], sConn[pConn]["received"], \
            sConn[pConn]["expected"], sConn[pConn]["sent"], sConn[pConn]["toSend"]
      put it into tHandled
   end if
   if tHandled is "unhandled" then
      try
         dispatch sStatusMessage to this card of the defaultStack with pConn, sConn[pConn]["state"], \
               sConn[pConn]["received"], sConn[pConn]["expected"], sConn[pConn]["sent"], sConn[pConn]["toSend"]
      end try
   end if
end tsnTellStatus

private function tsnRun pURL, @xHeaders, @rOutHeaders, @rResult, @rBytes, pSettings, pRequest
   local tRequest, tAnswer, tUpload
   put pRequest into tRequest
   tsnBuild tRequest, pURL, xHeaders, pSettings
   put 0 into rBytes
   put empty into rOutHeaders
   try
      put hxtNetSendSync(tRequest) into tAnswer
   catch tError
      put "tsneterr:" && tsnPlain(tError) into rResult
      return empty
   end try

   put tAnswer["headers"] into rOutHeaders
   if tRequest["sentHeaders"] is true then put tAnswer["sentHeaders"] into xHeaders
   if tAnswer["curlCode"] is not empty and tAnswer["curlCode"] is not 0 then
      put tsnError(tAnswer["curlCode"], tAnswer["error"]) into rResult
      return tAnswer["body"]
   end if
   put tAnswer["status"] into rResult
   put tsnUploadSize(tRequest) into tUpload
   if tUpload > 0 and tRequest["method"] is not "POST" then
      put tUpload into rBytes
   else if tAnswer["file"] is not empty then
      put tsnUploadSize(tsnFileRequest(tAnswer["file"])) into rBytes
   else
      put the number of bytes in tAnswer["body"] into rBytes
   end if
   return tAnswer["body"]
end tsnRun

private function tsnFileRequest pPath
   local tRequest
   put pPath into tRequest["uploadFile"]
   return tRequest
end tsnFileRequest
