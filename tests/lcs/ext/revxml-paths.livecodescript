script "TestRevXMLPaths"
/*
Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

-- revXML finds the file of revXMLCreateTreeFromFile, of
-- xsltLoadStylesheetFromFile and of xsltApplyStylesheetFile with
-- libexternal's os_path_resolve, which follows a link to the file it
-- names. Linux made that path with new[], Mac and Windows with malloc;
-- revXML freed the first one's with delete[] and the two others' with
-- free, so on every platform one of them was freed with the wrong
-- function. That was harmless with the allocators the engine runs on, but
-- an engine built with AddressSanitizer ended there
-- (.github/workflows/asan.yml runs these tests on one every night). A
-- link, absolute or relative, took the path through four more frees of
-- the wrong kind on Linux. Windows has no such links to make here.

local sFolder

on TestSetup
   TestSkipIfNot "external", "revxml"
   TestSkipIfNot "shell"
   TestSkipIf "platform", "Win32"
   TestLoadExternal "revxml"
   put the tempName into sFolder
   create folder sFolder
end TestSetup

on TestTearDown
   if sFolder is not empty and there is a folder sFolder then
      get shell("rm -rf" && quote & sFolder & quote)
   end if
end TestTearDown

private command _Link pTarget, pLink
   get shell("ln -s" && quote & pTarget & quote && quote & pLink & quote)
end _Link

-- The file, a link that names it in full, and one that names it from the
-- link's own folder
private function _Paths pName, pExtension
   local tFile
   put sFolder & slash & pName & "." & pExtension into tFile
   _Link tFile, sFolder & "/link." & pExtension
   _Link pName & "." & pExtension, sFolder & "/relative." & pExtension
   return tFile & return & sFolder & "/link." & pExtension & return & sFolder & "/relative." & pExtension
end _Paths

on TestATreeIsReadThroughALink
   local tPath, tTree
   put "<a><b>1</b></a>" into URL ("binfile:" & sFolder & "/real.xml")
   repeat for each line tPath in _Paths("real", "xml")
      set the itemDelimiter to slash
      put revXMLCreateTreeFromFile(tPath, false, true, false) into tTree
      TestAssert "read as" && the last item of tPath, tTree is an integer
      if tTree is not an integer then
         next repeat
      end if
      TestAssert "its contents, as" && the last item of tPath, revXMLNodeContents(tTree, "/a/b") is "1"
      revXMLDeleteTree tTree
   end repeat
end TestATreeIsReadThroughALink

on TestAStylesheetIsReadThroughALink
   local tTree, tPath, tStylesheet
   put "<xsl:stylesheet version=" & quote & "1.0" & quote && \
         "xmlns:xsl=" & quote & "http://www.w3.org/1999/XSL/Transform" & quote & ">" & \
         "<xsl:output method=" & quote & "text" & quote & "/>" & \
         "<xsl:template match=" & quote & "/" & quote & ">[<xsl:value-of select=" & quote & "/a/b" & quote & "/>]" & \
         "</xsl:template></xsl:stylesheet>" into URL ("binfile:" & sFolder & "/real.xsl")
   put revXMLCreateTree("<a><b>1</b></a>", false, true, false) into tTree
   TestAssert "the document", tTree is an integer
   repeat for each line tPath in _Paths("real", "xsl")
      set the itemDelimiter to slash
      put xsltLoadStylesheetFromFile(tPath) into tStylesheet
      TestAssert "loaded as" && the last item of tPath, tStylesheet is an integer
      TestAssert "applied, loaded as" && the last item of tPath, \
            xsltApplyStylesheet(tTree, tStylesheet) is "[1]"
      TestAssert "applied from the file as" && the last item of tPath, \
            xsltApplyStylesheetFile(tTree, tPath) is "[1]"
   end repeat
   revXMLDeleteTree tTree
end TestAStylesheetIsReadThroughALink
