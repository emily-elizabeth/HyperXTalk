# Browser widget: web pages can call only the handlers in javascriptHandlers (security)

On Windows (WebView2) and Linux (WebKitGTK), a page shown in a browser
widget could call any handler of the widget's object, not just those in
its `javascriptHandlers` property: a page can post a message naming any
handler to the bridge the widget sets up, and those two platforms passed
every name on. They now check the name against `javascriptHandlers` first,
as macOS always has, and ignore a message naming any other handler.

Every handler listed in `javascriptHandlers` is still callable from the
page in the same way as before (`liveCode.myHandler(...)` on Linux,
`livecode.myHandler(...)` on Windows), whichever way the list is written:
the check reads the list the same way each platform's page script does.
