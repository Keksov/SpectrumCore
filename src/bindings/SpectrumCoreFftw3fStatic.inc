{$LINKLIB fftw3f}
{$IFDEF WINDOWS}
{$LINKLIB ucrt}
{$ELSE}
{$LINKLIB m}
{$ENDIF}
