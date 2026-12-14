script "DocsSiteBuilder"
/*
Builds the Dictionary and the Guides as a static web site.

The IDE shows its documentation in a browser widget: two pages made from the
templates in ide/Documentation/html_viewer, plus a data file each. This makes
the same two pages into a folder that any web server can serve (GitHub Pages
in CI), using the same parser the IDE uses (ide-support/revdocsparser).

Run it headless with the standalone engine:

   standalone-community -ui tools/docs/build_docs_site.livecodescript REPO BIN OUT

REPO  the source checkout
BIN   a build output folder: its modules/lci decides which Builder modules
      are documented, and its packaged_extensions are the extensions listed
      (those for other platforms are added from REPO/extensions)
OUT   the folder to write the site into (created if missing)

Exits with status 1 and a message on stderr if anything is missing.
*/

local sRepo, sBin, sOut
local sExtensionsA

on startup
   send "docsSiteMain" to me in 0
end startup

on errorDialog pExecutionError
   fail "script error:" && line 1 to 3 of pExecutionError
end errorDialog

-- With no parameters the folders come from the command line.
command docsSiteMain pRepo, pBin, pOut
   if pRepo is empty then
      -- the arguments are the ones after this script's own path
      local tArgs, tSeen
      repeat for each element tArg in the commandArguments
         if tSeen then
            put tArg into tArgs[1 + the number of elements of tArgs]
         else if tArg ends with ".livecodescript" then
            put true into tSeen
         end if
      end repeat
      put tArgs[1] into pRepo
      put tArgs[2] into pBin
      put tArgs[3] into pOut
   end if
   put pathOf(pRepo) into sRepo
   put pathOf(pBin) into sBin
   put pathOf(pOut) into sOut
   if sRepo is empty or sBin is empty or sOut is empty then
      fail "usage: build_docs_site.livecodescript REPO BIN OUT"
   end if
   if there is no folder (sRepo & "/docs/dictionary") then
      fail "no docs/dictionary in" && sRepo
   end if
   if there is no folder (sBin & "/modules/lci") then
      fail "no modules/lci in" && sBin
   end if

   start using stack (sRepo & "/ide-support/revdocsparser.livecodescript")

   ensureFolder sOut
   ensureFolder sOut & "/data"

   buildAPI
   buildGuides
   copyViewer
   writePage "api"
   writePage "guide"
   writeIndex

   say "Built the docs site in" && sOut
   quit 0
end docsSiteMain

----------------------------------------------------------------
-- Dictionary
----------------------------------------------------------------

private command buildAPI
   local tScript, tBuilder

   -- The script dictionary and glossary
   local tLibA
   put "Script" into tLibA["display name"]
   put revDocsModifyForUrl("Script") into tLibA["name"]
   put "HyperXTalk" into tLibA["author"]
   put "dictionary" into tLibA["type"]
   put revDocsParseDictionaryToLibraryArray(sRepo & "/docs") into tLibA["doc"]
   if tLibA["doc"] is empty then
      fail "no dictionary entries parsed from" && sRepo & "/docs"
   end if
   say "Script:" && the number of elements of tLibA["doc"] && "entries"
   addDocs revDocsFormatLibraryDocArrayAsJSON(tLibA), tScript

   -- The Data Grid
   put revDocsParseDocFileToLibraryArray(sRepo & \
         "/ide/Documentation/dictionary/datagrid.lcdoc", "DataGrid", "LiveCode") into tLibA
   addDocs revDocsFormatLibraryDocArrayAsJSON(tLibA), tScript

   -- The Builder language and its modules
   local tModuleList, tDoc, tParsedA, tCount
   put revDocsGetBuiltinModuleList(sBin & "/modules/lci", sRepo) into tModuleList
   put empty into tLibA
   set the itemDelimiter to "."
   repeat for each line tFile in tModuleList
      if item -1 of tFile is "lcdoc" then
         put revDocsUtf8FileContents(tFile) into tDoc
      else
         put revDocsGenerateDocsFileFromModularFile(tFile) into tDoc
      end if
      if tDoc is empty then next repeat
      put revDocsParseDocText(tDoc) into tParsedA
      repeat for each key tEntry in tParsedA["doc"]
         add 1 to tCount
         put tParsedA["doc"][tEntry] into tLibA["doc"][tCount]
      end repeat
   end repeat
   put "Builder" into tLibA["display name"]
   put revDocsModifyForUrl("Builder") into tLibA["name"]
   put "HyperXTalk" into tLibA["author"]
   put "dictionary" into tLibA["type"]
   say "Builder:" && tCount && "entries"
   addDocs revDocsFormatLibraryDocArrayAsJSON(tLibA), tBuilder

   -- The extensions: a module is documented with
   -- Builder, a library or widget with Script (as in the IDE)
   local tJSON
   repeat for each element tExtA in documentedExtensions()
      put revDocsParseDocTextToLibraryArray(tExtA["folder"] & "/api.lcdoc", \
            tExtA["api"], tExtA["title"], tExtA["author"]) into tLibA
      put revDocsFormatLibraryDocArrayAsJSON(tLibA) into tJSON
      if tExtA["type"] is "module" then
         addDocs tJSON, tBuilder
      else
         addDocs tJSON, tScript
      end if
   end repeat
   local tData
   put "var dictionary_data =" & return & "{" & return & tab & quote & "docs" & quote & ":[" & \
         revDocsCreateAPIJSON("Script", "script", "", tScript) & comma & \
         revDocsCreateAPIJSON("Builder", "builder", "", tBuilder) & \
         return & tab & "]" & return & "}" into tData
   writeText sOut & "/data/built_api.js", tData
end buildAPI

private command addDocs pJSON, @xData
   if pJSON is empty then exit addDocs
   if xData is empty then
      put pJSON into xData
   else
      put comma & pJSON after xData
   end if
end addDocs

-- Returns a numbered array, one element for each documented extension:
-- its name, title, author, type, folder, and the text of its api.lcdoc.
--
-- The extensions the build packaged come first: those have a manifest.
-- The site is built on Linux, though, whose build leaves out the
-- extensions for other platforms (the Mac-only ones, say). Those are read
-- from the source tree: every extension extensions.gyp builds on some
-- desktop platform, and that is not listed yet.
private function documentedExtensions
   if sExtensionsA is not empty then return sExtensionsA

   local tSeenA, tCount, tRoot, tFolders
   put sBin & "/packaged_extensions" into tRoot
   if there is a folder tRoot then
      put folders(tRoot) into tFolders
      filter tFolders without ".*"
      sort tFolders
      repeat for each line tFolder in tFolders
         addPackagedExtension tRoot & slash & tFolder, tSeenA, tCount
      end repeat
   end if
   say "Extensions from the build:" && tCount + 0

   local tGyp, tSource, tFromSource, tOS
   put revDocsUtf8FileContents(sRepo & "/extensions/extensions.gyp") into tGyp
   repeat for each line tLine in tGyp
      -- a line that is commented out is an extension that is not built
      if char 1 of word 1 of tLine is "#" then next repeat
      -- the sources after an OS condition are built for that OS only:
      -- the Dictionary is for the desktop platforms
      if tLine contains "target_name" then put empty into tOS
      get matchText(tLine, "OS == " & quote & "(\w+)" & quote, tOS)
      if tOS is not empty and tOS is not among the items of "mac,win,linux" then next repeat
      if not matchText(tLine, "'((?:libraries|modules|script-libraries|widgets)/[^/']+/[^/']+\.(?:lcb|livecodescript))'", tSource) then next repeat
      put sRepo & "/extensions/" & tSource into tSource
      if there is no file tSource then next repeat
      addSourceExtension tSource, tSeenA, tCount
      if the result then add 1 to tFromSource
   end repeat
   say "Extensions from the source tree:" && tFromSource + 0
   return sExtensionsA
end documentedExtensions

-- Adds the packaged extension in a folder to sExtensionsA.
private command addPackagedExtension pFolder, @xSeenA, @xCount
   local tManifest, tValue, tExtA
   put revDocsUtf8FileContents(pFolder & "/manifest.xml") into tManifest
   if tManifest is empty then exit addPackagedExtension
   put revDocsUtf8FileContents(pFolder & "/api.lcdoc") into tExtA["api"]
   if tExtA["api"] is empty then exit addPackagedExtension
   put pFolder into tExtA["folder"]
   repeat for each item tKey in "name,title,author,type"
      put empty into tValue
      get matchText(tManifest, "<" & tKey & ">([^<]*)</" & tKey & ">", tValue)
      replace "&lt;" with "<" in tValue
      replace "&gt;" with ">" in tValue
      replace "&quot;" with quote in tValue
      replace "&apos;" with "'" in tValue
      replace "&amp;" with "&" in tValue
      put tValue into tExtA[tKey]
   end repeat
   if tExtA["name"] is empty or xSeenA[tExtA["name"]] then exit addPackagedExtension
   put true into xSeenA[tExtA["name"]]
   add 1 to xCount
   put tExtA into sExtensionsA[xCount]
end addPackagedExtension

-- Adds the extension a source file is the main file of to sExtensionsA,
-- unless one of its name is listed already. The source tree has no
-- manifest, so the name and type come from the api.lcdoc beside the file
-- (made from the file's doc comments if there is none), and the title and
-- author from there or from the file's own metadata. Returns true if it
-- added the extension.
private command addSourceExtension pSource, @xSeenA, @xCount
   local tFolder, tExtA, tText
   set the itemDelimiter to slash
   put item 1 to -2 of pSource into tFolder
   put tFolder into tExtA["folder"]
   put revDocsUtf8FileContents(pSource) into tText

   put revDocsUtf8FileContents(tFolder & "/api.lcdoc") into tExtA["api"]
   if tExtA["api"] is empty then
      if pSource ends with ".lcb" then
         put revDocsGenerateDocsFileFromText(tText, pSource) into tExtA["api"]
      else
         -- a script library is named after its stack, so the parser
         -- wants the stack (as in the IDE)
         local tStack
         try
            put the long id of stack pSource into tStack
         end try
         if tStack is empty then return false
         put revDocsGenerateDocsFileFromText(the script of tStack, tStack) into tExtA["api"]
      end if
   end if
   if tExtA["api"] is empty then return false

   put docField(tExtA["api"], "Library") into tExtA["name"]
   if tExtA["name"] is empty or xSeenA[tExtA["name"]] then return false

   put toLower(docField(tExtA["api"], "Type")) into tExtA["type"]
   set the itemDelimiter to comma
   repeat for each item tKey in "title,author"
      put docField(tExtA["api"], tKey) into tExtA[tKey]
      if tExtA[tKey] is empty then
         -- a Builder source says: metadata title is "..."
         get matchText(tText, "(?mi)^\s*metadata\s+" & tKey & "\s+is\s+" & quote & "([^" & quote & "]*)" & quote, tExtA[tKey])
      end if
   end repeat

   put true into xSeenA[tExtA["name"]]
   add 1 to xCount
   put tExtA into sExtensionsA[xCount]
   say "  from source:" && tExtA["name"] && "(" & tExtA["type"] & ")"
   return true
end addSourceExtension

-- Returns the value of a one-line field ("Title: Clock") of an lcdoc text.
private function docField pDoc, pField
   local tValue
   get matchText(pDoc, "(?mi)^" & pField & "[ \t]*:[ \t]*(\S.*)$", tValue)
   return word 1 to -1 of tValue
end docField

----------------------------------------------------------------
-- Guides
----------------------------------------------------------------

-- The guide pages find their pictures in <location>/images, where the
-- location is "ide", "repo" or, for an extension's guide, a folder. On the
-- site those are guides/ide, guides/repo and guides/<extension name>.
private command buildGuides
   local tIDEGuides, tRepoGuides
   put sRepo & "/ide/Documentation/guides" into tIDEGuides
   put sRepo & "/docs/guides" into tRepoGuides

   local tFoldersA
   put tIDEGuides into tFoldersA[1]["folder"]
   put "ide" into tFoldersA[1]["location"]
   put tRepoGuides into tFoldersA[2]["folder"]
   put "repo" into tFoldersA[2]["location"]

   local tOrderedA, tData, tCount
   put revDocsOrderedGuideData(tFoldersA, tIDEGuides) into tOrderedA
   repeat for each element tGuideA in tOrderedA
      addDocs tab & "{" & return & revDocsFormatGuideDataAsJSON(tGuideA) & return & tab & "}", tData
      add 1 to tCount
   end repeat
   copyFolder tIDEGuides & "/images", sOut & "/guides/ide/images"
   copyFolder tRepoGuides & "/images", sOut & "/guides/repo/images"

   local tGuideFile, tExtGuideA
   repeat for each element tExtA in documentedExtensions()
      put tExtA["folder"] & "/guide.md" into tGuideFile
      if there is no file tGuideFile then
         put tExtA["folder"] & "/docs/guide/guide.md" into tGuideFile
      end if
      if there is no file tGuideFile then next repeat
      put empty into tExtGuideA
      put revDocsUtf8FileContents(tGuideFile) into tExtGuideA["data"]
      if tExtGuideA["data"] is empty then next repeat
      put tExtA["name"] into tExtGuideA["name"]
      put tExtA["title"] into tExtGuideA["display name"]
      if tExtA["title"] is empty then put tExtA["name"] into tExtGuideA["display name"]
      put "Extensions" into tExtGuideA["group"]
      put "guides/" & tExtA["name"] into tExtGuideA["location"]
      addDocs tab & "{" & return & revDocsFormatGuideDataAsJSON(tExtGuideA) & return & tab & "}", tData
      add 1 to tCount
      set the itemDelimiter to slash
      copyFolder item 1 to -2 of tGuideFile & "/images", sOut & "/guides/" & tExtA["name"] & "/images"
   end repeat
   say "Guides:" && tCount

   writeText sOut & "/data/built_guide.js", "var tUserGuideData =" & return & "{" & return & \
         tab & quote & "guides" & quote & ":[" & tData & return & tab & "]" & return & "}"
end buildGuides

----------------------------------------------------------------
-- Pages
----------------------------------------------------------------

private command copyViewer
   local tViewer
   put sRepo & "/ide/Documentation/html_viewer" into tViewer
   repeat for each item tFolder in "css,fonts,js,resources/media"
      copyFolder tViewer & slash & tFolder, sOut & "/html_viewer/" & tFolder
   end repeat
end copyViewer

-- Fills in a page template the way revIDEGenerateDictionaryHTML does. The
-- names of the locals are the ones the templates ask for.
private command writePage pWhich
   local tDocsCSSFolder, tDocsJSFolder, tDataPath
   local tIDEGuidesFolder, tRepoGuidesFolder
   local tLibraryName, tEntryName, tEntryType
   put "html_viewer/css" into tDocsCSSFolder
   put "html_viewer/js" into tDocsJSFolder
   put "data/built_" & pWhich & ".js" into tDataPath
   put "guides/ide" into tIDEGuidesFolder
   put "guides/repo" into tRepoGuidesFolder

   local tTemplate
   put revDocsUtf8FileContents(sRepo & "/ide/Documentation/html_viewer/" & pWhich & ".html.template") into tTemplate
   if tTemplate is empty then
      fail "no" && pWhich & ".html.template"
   end if
   put merge(tTemplate) into tTemplate

   -- The IDE has a window for each page. On the web each page needs a
   -- link to the other.
   local tLink
   if pWhich is "api" then
      put siteLink("guide.html", "Guides") into tLink
   else
      put siteLink("api.html", "Dictionary") into tLink
   end if
   replace "</body>" with tLink & return & "</body>" in tTemplate
   writeText sOut & slash & pWhich & ".html", tTemplate
end writePage

-- The Dictionary page cancels every click that lands in the rectangle of
-- its list of entries, which is as tall as the list is long and so covers
-- this link too: the link goes to its page itself.
private function siteLink pPage, pLabel
   return "<a href=" & quote & pPage & quote && \
         "onclick=" & quote & "window.location.href=this.href;return false;" & quote && \
         "style=" & quote & \
         "position:fixed;right:14px;bottom:12px;z-index:2000;padding:6px 14px;" & \
         "border-radius:16px;background:#337ab7;color:#fff;font:13px sans-serif;" & \
         "text-decoration:none;box-shadow:0 1px 4px rgba(0,0,0,.4)" & quote & ">" & \
         pLabel & "</a>"
end siteLink

private command writeIndex
   writeText sOut & "/index.html", "<!DOCTYPE html>" & return & \
         "<html lang='en'><head><meta charset='utf-8'>" & return & \
         "<meta http-equiv='refresh' content='0; url=api.html'>" & return & \
         "<title>HyperXTalk Documentation</title></head>" & return & \
         "<body><p><a href='api.html'>Dictionary</a> · <a href='guide.html'>Guides</a></p></body></html>" & return
   -- Without this GitHub Pages runs the files through Jekyll
   writeText sOut & "/.nojekyll", empty
end writeIndex

----------------------------------------------------------------
-- Files
----------------------------------------------------------------

private function pathOf pPath
   if pPath is empty then return empty
   replace backslash with slash in pPath
   if the last char of pPath is slash then delete the last char of pPath
   if char 1 of pPath is not slash and char 2 of pPath is not ":" then
      put the defaultFolder & slash before pPath
   end if
   return pPath
end pathOf

private command ensureFolder pPath
   local tPath
   set the itemDelimiter to slash
   repeat for each item tPart in pPath
      put tPart & slash after tPath
      if tPart is empty then next repeat
      if there is no folder tPath then
         create folder tPath
      end if
   end repeat
   if there is no folder pPath then
      fail "could not create" && pPath
   end if
end ensureFolder

-- Copies the files of a folder, and of the folders in it. A missing source
-- folder is not an error (not every guide has pictures).
private command copyFolder pFrom, pTo
   if there is no folder pFrom then exit copyFolder
   ensureFolder pTo
   local tFiles, tFolders
   put files(pFrom) into tFiles
   filter tFiles without ".*"
   repeat for each line tFile in tFiles
      put url ("binfile:" & pFrom & slash & tFile) into url ("binfile:" & pTo & slash & tFile)
      if the result is not empty then
         fail "could not copy" && pFrom & slash & tFile & ":" && the result
      end if
   end repeat
   put folders(pFrom) into tFolders
   filter tFolders without ".*"
   repeat for each line tFolder in tFolders
      copyFolder pFrom & slash & tFolder, pTo & slash & tFolder
   end repeat
end copyFolder

private command writeText pFile, pText
   put textEncode(pText, "utf-8") into url ("binfile:" & pFile)
   if the result is not empty then
      fail "could not write" && pFile & ":" && the result
   end if
end writeText

private command say pMessage
   write pMessage & return to stdout
end say

private command fail pMessage
   write "build_docs_site:" && pMessage & return to stderr
   quit 1
end fail
