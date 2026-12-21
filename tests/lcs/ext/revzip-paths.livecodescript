script "TestRevZipPaths"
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

-- revZip finds each archive's file with libexternal's os_path_resolve,
-- which follows a link to the file it names. On Linux the path it gave
-- was made with new[] and revZip freed it with free (on Mac and Windows,
-- malloc made it): harmless with the allocators the engine runs on, but
-- an engine built with AddressSanitizer ended on every archive revZip
-- opened (.github/workflows/asan.yml runs these tests on one every
-- night). A link, absolute or relative, took the path through four more
-- frees of the wrong kind. Windows has no such links to make here.

local sFolder

on TestSetup
   TestSkipIfNot "external", "revzip"
   TestSkipIfNot "shell"
   TestSkipIf "platform", "Win32"
   TestLoadExternal "revzip"
   put the tempName into sFolder
   create folder sFolder
end TestSetup

on TestTearDown
   -- (rm, as the folder holds a link to no file, which the engine does not
   -- list)
   if sFolder is not empty and there is a folder sFolder then
      get shell("rm -rf" && quote & sFolder & quote)
   end if
end TestTearDown

private command _Link pTarget, pLink
   get shell("ln -s" && quote & pTarget & quote && quote & pLink & quote)
end _Link

on TestAnArchiveOpensThroughALink
   local tData, tArchive, tPaths, tPath, tItems, tOut
   put "hello" into tData
   put sFolder & "/real.zip" into tArchive
   revZipOpenArchive tArchive, "write"
   TestAssert "the archive is made", the result is empty
   revZipAddItemWithData tArchive, "hello.txt", "tData"
   revZipCloseArchive tArchive
   TestAssert "the archive is written", there is a file tArchive

   -- a link that names its file in full, and one that names it from the
   -- link's own folder
   _Link tArchive, sFolder & "/link.zip"
   _Link "real.zip", sFolder & "/relative.zip"
   TestAssert "the links are made", there is a file (sFolder & "/link.zip") and \
         there is a file (sFolder & "/relative.zip")

   put tArchive & return & sFolder & "/link.zip" & return & sFolder & "/relative.zip" into tPaths
   repeat for each line tPath in tPaths
      set the itemDelimiter to slash
      revZipOpenArchive tPath, "read"
      TestAssert "opened as" && the last item of tPath, the result is empty
      put revZipEnumerateItems(tPath) into tItems
      TestAssert "its items, as" && the last item of tPath, tItems is ("hello.txt" & return)
      put empty into tOut
      revZipExtractItemToVariable tPath, "hello.txt", "tOut"
      TestAssert "its item, as" && the last item of tPath, tOut is "hello"
      revZipCloseArchive tPath
      TestAssert "closed as" && the last item of tPath, the result is empty
   end repeat
end TestAnArchiveOpensThroughALink

on TestALinkToNothingIsNoArchive
   local tLink
   put sFolder & "/dangling.zip" into tLink
   _Link sFolder & "/nothing.zip", tLink
   revZipOpenArchive tLink, "read"
   TestAssert "a link to no file opens no archive", the result begins with "ziperr"
end TestALinkToNothingIsNoArchive
