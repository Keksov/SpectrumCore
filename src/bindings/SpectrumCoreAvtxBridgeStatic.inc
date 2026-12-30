{$LINKLIB avtx_bridge}
{$LINKLIB m}
{$IFDEF WINDOWS}
{$LINKLIB ucrt}
{ ucrtbase is the UCRT itself, not a second runtime: ucrt from SpectrumCoreFftw3fStatic.inc lands before
  avtx_bridge, so the bridge's calloc and sincos need a library after it. msvcrt.dll here gave them a heap
  of its own, and freeing its calloc through the UCRT killed the worker (F-0180). }
{$LINKLIB ucrtbase}
{$ENDIF}
