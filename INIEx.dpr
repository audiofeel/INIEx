program INIEx;

{$APPTYPE CONSOLE}
{$WEAKLINKRTTI ON}
{$RTTI EXPLICIT METHODS([]) PROPERTIES([]) FIELDS([])}
{ Light variant: NO uses clause at all (System only).
  System.SysUtils / System.Classes / System.Math are replaced by small local
  helpers and kernel32 imports declared below. Command syntax, output format
  and exit codes (0 ok, 1 no args, 2 error) are unchanged.
  NOT compiled/tested by the author of this edit. }

type
  TStrArr = array of string;

  // Replacement for Exception: raise/except work with any TObject descendant.
  TFAError = class(TObject)
  public
    Msg: string;
    constructor Create(const AMsg: string);
  end;

  // Replacement for TSection with two TStringList. Keeps the TStringList quirk
  // that "Values[Key] := ''" removes the entry (so a key with an empty value is
  // listed in KeysOrder but HasValue returns False).
  TSection = class
  public
    KeysOrder: TStrArr;
    Names: TStrArr;
    Vals: TStrArr;
    function IndexOfName(const Key: string): Integer;
    function GetValue(const Key: string): string;
    procedure SetValue(const Key, Val: string);
    procedure AddKeyOrder(const Key: string);
  end;

  TIniDB = class
  private
    FNames: TStrArr;
    FSecs: array of TSection;
    function IndexOfSection(const NormName: string): Integer;
  public
    destructor Destroy; override;
    procedure Clear;
    function EnsureSection(const Name: string): TSection;
    procedure LoadFromFile(const FileName: string);
    function HasSection(const Sec: string): Boolean;
    function HasValue(const Sec, Key: string): Boolean;
    function ReadString(const Sec, Key: string): string;
    function GetSectionKeysCount(const Sec: string): Integer;
    function GetSectionKey(const Sec: string; Idx: Integer): string;
    function GetSubSections(const MainSec: string; RootOnly: Boolean): TStrArr;
    function GetSubSectionsCount(const MainSec: string;
      RootOnly: Boolean): Integer;
    function GetSubSection(const MainSec: string; Idx: Integer;
      RootOnly: Boolean): string;
  end;

const
  FA_GENERIC_READ = Cardinal($80000000);
  FA_GENERIC_WRITE = Cardinal($40000000);
  FA_FILE_SHARE_READ = 1;
  FA_CREATE_ALWAYS = 2;
  FA_OPEN_EXISTING = 3;
  FA_FILE_ATTRIBUTE_NORMAL = $80;
  FA_FILE_ATTRIBUTE_DIRECTORY = $10;
  FA_INVALID_FILE_ATTRIBUTES = Cardinal($FFFFFFFF);
  FA_INVALID_FILE_SIZE = Cardinal($FFFFFFFF);
  FA_INVALID_HANDLE = High(THandle);
  FA_ERROR_PATH_NOT_FOUND = 3;
  FA_ERROR_ALREADY_EXISTS = 183;
  FA_FORMAT_MESSAGE_IGNORE_INSERTS = $00000200;
  FA_FORMAT_MESSAGE_FROM_SYSTEM = $00001000;
  FA_LOCALE_USER_DEFAULT = $0400;
  FA_NORM_IGNORECASE = 1;
  FA_CSTR_EQUAL = 2;

function FACreateFileW(lpFileName: PWideChar;
  dwDesiredAccess, dwShareMode: Cardinal; lpSecurityAttributes: Pointer;
  dwCreationDisposition, dwFlagsAndAttributes: Cardinal; hTemplateFile: THandle)
  : THandle; stdcall; external 'kernel32.dll' name 'CreateFileW';

function FAReadFile(hFile: THandle; lpBuffer: Pointer;
  nNumberOfBytesToRead: Cardinal; var lpNumberOfBytesRead: Cardinal;
  lpOverlapped: Pointer): LongBool; stdcall;
  external 'kernel32.dll' name 'ReadFile';

function FAWriteFile(hFile: THandle; lpBuffer: Pointer;
  nNumberOfBytesToWrite: Cardinal; var lpNumberOfBytesWritten: Cardinal;
  lpOverlapped: Pointer): LongBool; stdcall;
  external 'kernel32.dll' name 'WriteFile';

function FAGetFileSize(hFile: THandle; lpFileSizeHigh: Pointer): Cardinal;
  stdcall; external 'kernel32.dll' name 'GetFileSize';

function FACloseHandle(hObject: THandle): LongBool; stdcall;
  external 'kernel32.dll' name 'CloseHandle';

function FAGetLastError: Cardinal; stdcall;
  external 'kernel32.dll' name 'GetLastError';

function FAGetFileAttributesW(lpFileName: PWideChar): Cardinal; stdcall;
  external 'kernel32.dll' name 'GetFileAttributesW';

function FACreateDirectoryW(lpPathName: PWideChar;
  lpSecurityAttributes: Pointer): LongBool; stdcall;
  external 'kernel32.dll' name 'CreateDirectoryW';

function FAFormatMessageW(dwFlags: Cardinal; lpSource: Pointer;
  dwMessageId, dwLanguageId: Cardinal; lpBuffer: PWideChar; nSize: Cardinal;
  Arguments: Pointer): Cardinal; stdcall;
  external 'kernel32.dll' name 'FormatMessageW';

function FACompareStringW(Locale, dwCmpFlags: Cardinal; lpString1: PWideChar;
  cchCount1: Integer; lpString2: PWideChar; cchCount2: Integer): Integer;
  stdcall; external 'kernel32.dll' name 'CompareStringW';

constructor TFAError.Create(const AMsg: string);
begin
  inherited Create;
  Msg := AMsg;
end;

{ ====================== Small RTL replacements ============================= }

function FAIntToStr(Value: Int64): string;
var
  S: ShortString;
begin
  Str(Value, S);
  Result := string(S);
end;

function FASysErrorMessage(ErrorCode: Cardinal): string;
var
  Buffer: array [0 .. 511] of WideChar;
  Len: Cardinal;
begin
  Len := FAFormatMessageW(FA_FORMAT_MESSAGE_FROM_SYSTEM or
    FA_FORMAT_MESSAGE_IGNORE_INSERTS, nil, ErrorCode, 0, @Buffer[0],
    Length(Buffer), nil);
  while (Len > 0) and ((Buffer[Len - 1] <= ' ') or (Buffer[Len - 1] = '.')) do
    Dec(Len);

  if Len = 0 then
    Result := 'System error code ' + FAIntToStr(ErrorCode)
  else
    SetString(Result, PWideChar(@Buffer[0]), Len);
end;

// Case-insensitive (Unicode-aware) compare, like TStringList.IndexOf / SameText.
function FASameText(const A, B: string): Boolean;
begin
  Result := FACompareStringW(FA_LOCALE_USER_DEFAULT, FA_NORM_IGNORECASE,
    PWideChar(A), Length(A), PWideChar(B), Length(B)) = FA_CSTR_EQUAL;
end;

// Same meaning as SysUtils.Trim (characters <= ' ').
function FATrim(const S: string): string;
var
  I, L: Integer;
begin
  L := Length(S);
  I := 1;
  while (I <= L) and (S[I] <= ' ') do
    Inc(I);
  if I > L then
    Exit('');
  while S[L] <= ' ' do
    Dec(L);
  Result := Copy(S, I, L - I + 1);
end;

function FALowerAscii(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'A') and (Result[I] <= 'Z') then
      Result[I] := Char(Ord(Result[I]) + 32);
end;

function FAPipeToBackslash(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if Result[I] = '|' then
      Result[I] := '\';
end;

// Collapses runs of '\' into one (same result as the repeated StringReplace).
function FACollapseBackslashes(const S: string): string;
var
  I, J: Integer;
begin
  Result := S;
  J := 0;
  for I := 1 to Length(Result) do
    if (Result[I] <> '\') or (J = 0) or (Result[J] <> '\') then
    begin
      Inc(J);
      Result[J] := Result[I];
    end;
  SetLength(Result, J);
end;

function FAExtractFilePath(const S: string): string;
var
  I: Integer;
begin
  I := Length(S);
  while (I > 0) and (S[I] <> '\') and (S[I] <> ':') do
    Dec(I);
  Result := Copy(S, 1, I);
end;

// True only for an existing regular file (not a directory).
function FAFileExists(const FileName: string): Boolean;
var
  Attr: Cardinal;
begin
  Attr := FAGetFileAttributesW(PWideChar(FileName));
  Result := (Attr <> FA_INVALID_FILE_ATTRIBUTES) and
    ((Attr and FA_FILE_ATTRIBUTE_DIRECTORY) = 0);
end;

function FADirectoryExists(const Dir: string): Boolean;
var
  Attr: Cardinal;
begin
  Attr := FAGetFileAttributesW(PWideChar(Dir));
  Result := (Attr <> FA_INVALID_FILE_ATTRIBUTES) and
    ((Attr and FA_FILE_ATTRIBUTE_DIRECTORY) <> 0);
end;

function FAForceDirectories(const Dir: string): Boolean;
var
  Path: string;
  I: Integer;
  Err: Cardinal;
begin
  Path := Dir;
  while (Length(Path) > 0) and (Path[Length(Path)] = '\') do
    SetLength(Path, Length(Path) - 1);
  if Path = '' then
    Exit(False);

  if FADirectoryExists(Path) then
    Exit(True);

  if FACreateDirectoryW(PWideChar(Path), nil) then
    Exit(True);

  Err := FAGetLastError;
  if Err = FA_ERROR_ALREADY_EXISTS then
    Exit(FADirectoryExists(Path));
  if Err <> FA_ERROR_PATH_NOT_FOUND then
    Exit(False);

  I := Length(Path);
  while (I > 0) and (Path[I] <> '\') do
    Dec(I);
  if I <= 1 then
    Exit(False);

  if not FAForceDirectories(Copy(Path, 1, I - 1)) then
    Exit(False);

  if FACreateDirectoryW(PWideChar(Path), nil) then
    Exit(True);

  Result := FADirectoryExists(Path);
end;

{ ============================== File I/O =================================== }

// Reads the whole file as UTF-8 (a UTF-8 BOM is skipped).
function ReadTextUtf8(const FileName: string): string;
var
  H: THandle;
  Size, Got, Total, Err: Cardinal;
  Buf: array of Byte;
  Off, Len: Integer;
  U8: UTF8String;
begin
  Result := '';

  H := FACreateFileW(PWideChar(FileName), FA_GENERIC_READ, FA_FILE_SHARE_READ,
    nil, FA_OPEN_EXISTING, FA_FILE_ATTRIBUTE_NORMAL, 0);
  if H = FA_INVALID_HANDLE then
  begin
    Err := FAGetLastError;
    raise TFAError.Create('Cannot open file "' + FileName + '". ' +
      FASysErrorMessage(Err));
  end;

  try
    Size := FAGetFileSize(H, nil);
    if (Size = FA_INVALID_FILE_SIZE) or (Size > $7FFFFFFF) then
      raise TFAError.Create('Cannot read file "' + FileName + '".');

    SetLength(Buf, Size);
    Total := 0;
    while Total < Size do
    begin
      Got := 0;
      if (not FAReadFile(H, @Buf[Total], Size - Total, Got, nil)) or (Got = 0)
      then
        raise TFAError.Create('Read error in file "' + FileName + '".');
      Inc(Total, Got);
    end;
  finally
    FACloseHandle(H);
  end;

  Off := 0;
  if (Size >= 3) and (Buf[0] = $EF) and (Buf[1] = $BB) and (Buf[2] = $BF) then
    Off := 3;
  Len := Integer(Size) - Off;
  if Len > 0 then
  begin
    SetString(U8, PAnsiChar(@Buf[Off]), Len);
    Result := string(U8);
  end;
end;

// Writes UTF-8 without BOM, creates missing directories, exclusive access.
procedure WriteTextUtf8(const FileName, Text: string);
var
  H: THandle;
  U8: UTF8String;
  Written, Err: Cardinal;
begin
  if FAExtractFilePath(FileName) <> '' then
    FAForceDirectories(FAExtractFilePath(FileName));

  U8 := UTF8String(Text);

  H := FACreateFileW(PWideChar(FileName), FA_GENERIC_WRITE, 0, nil,
    FA_CREATE_ALWAYS, FA_FILE_ATTRIBUTE_NORMAL, 0);
  if H = FA_INVALID_HANDLE then
  begin
    Err := FAGetLastError;
    raise TFAError.Create('Cannot create file "' + FileName + '". ' +
      FASysErrorMessage(Err));
  end;

  try
    if Length(U8) > 0 then
    begin
      Written := 0;
      if (not FAWriteFile(H, PAnsiChar(U8), Length(U8), Written, nil)) or
        (Written <> Cardinal(Length(U8))) then
        raise TFAError.Create('Write error in file "' + FileName + '".');
    end;
  finally
    FACloseHandle(H);
  end;
end;

// Same splitting rules as TStrings.SetTextStr: CR, LF, CRLF; stops at #0;
// no trailing empty line after the last line break.
procedure SplitLines(const Text: string; out Lines: TStrArr);
var
  P, Start: PWideChar;
  S: string;
  N: Integer;
begin
  SetLength(Lines, 0);
  N := 0;
  P := PWideChar(Text);
  while P^ <> #0 do
  begin
    Start := P;
    while (P^ <> #0) and (P^ <> #10) and (P^ <> #13) do
      Inc(P);
    SetString(S, Start, Integer(P - Start));

    if N = Length(Lines) then
      SetLength(Lines, N + N div 2 + 16);
    Lines[N] := S;
    Inc(N);

    if P^ = #13 then
      Inc(P);
    if P^ = #10 then
      Inc(P);
  end;
  SetLength(Lines, N);
end;

procedure LinesAdd(var L: TStrArr; const S: string);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := S;
end;

procedure LinesInsert(var L: TStrArr; Idx: Integer; const S: string);
var
  I: Integer;
begin
  SetLength(L, Length(L) + 1);
  for I := High(L) downto Idx + 1 do
    L[I] := L[I - 1];
  L[Idx] := S;
end;

// Same as TStringList.Text: every line, including the last, ends with CRLF.
function LinesToText(const L: TStrArr): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(L) do
    Result := Result + L[I] + #13#10;
end;

{ ============================ Utils ( StrUtils) ============================ }
function StartsWith(const S, Prefix: string): Boolean;
begin
  Result := (Length(S) >= Length(Prefix)) and
    (Copy(S, 1, Length(Prefix)) = Prefix);
end;

function EndsWith(const S, Suffix: string): Boolean;
begin
  Result := (Length(S) >= Length(Suffix)) and
    (Copy(S, Length(S) - Length(Suffix) + 1, Length(Suffix)) = Suffix);
end;

// '|' -> '\', trim, collapse '\\', strip leading/trailing '\'.
// (One function instead of the former NormalizePath + NormalizeSecPath:
// both produce the same result.)
function NormalizePath(const S: string): string;
var
  R: string;
begin
  R := FACollapseBackslashes(FATrim(FAPipeToBackslash(S)));
  while (Length(R) > 0) and (R[1] = '\') do
    Delete(R, 1, 1);
  while (Length(R) > 0) and (R[Length(R)] = '\') do
    Delete(R, Length(R), 1);
  Result := R;
end;

function BuildTargetSection(const MainSec, SubSec: string): string;
var
  A, B: string;
begin
  A := FAPipeToBackslash(MainSec);
  B := FAPipeToBackslash(SubSec);

  if (A <> '') and EndsWith(A, '\') then
    Delete(A, Length(A), 1);
  if (B <> '') and StartsWith(B, '\') then
    Delete(B, 1, 1);

  if (A <> '') and (B <> '') then
    Result := A + '\' + B
  else if A <> '' then
    Result := A
  else
    Result := B;

  Result := FACollapseBackslashes(Result);
end;

{ ====== WRITE helpers (minimal dependencies; preserve comments/order) ====== }

function IsSectionLine(const Line: string): Boolean;
begin
  Result := (Line <> '') and (Line[1] = '[') and (Line[Length(Line)] = ']');
end;

function FindSectionRange(const L: TStrArr; const Section: string;
  out FirstIdx, AfterIdx: Integer): Boolean;
var
  I, J: Integer;
  Canon, Line, Name: string;
begin
  Result := False;
  FirstIdx := -1;
  AfterIdx := Length(L);
  Canon := NormalizePath(Section);

  for I := 0 to High(L) do
  begin
    Line := FATrim(L[I]);
    if IsSectionLine(Line) then
    begin
      Name := Copy(Line, 2, Length(Line) - 2);
      if NormalizePath(Name) = Canon then
      begin
        FirstIdx := I;
        AfterIdx := Length(L);
        for J := I + 1 to High(L) do
        begin
          Line := FATrim(L[J]);
          if IsSectionLine(Line) then
          begin
            AfterIdx := J;
            Break;
          end;
        end;
        Exit(True);
      end;
    end;
  end;
end;

function SetIniValue(const FileName, Section, Key, Value: string): Boolean;
var
  L: TStrArr;
  S, T: string;
  FirstIdx, AfterIdx, I, Eq: Integer;
  Found: Boolean;
begin
  Result := False;
  if FATrim(Key) = '' then
    Exit;

  SetLength(L, 0);
  if FAFileExists(FileName) then
    SplitLines(ReadTextUtf8(FileName), L);

  if not FindSectionRange(L, Section, FirstIdx, AfterIdx) then
  begin
    if (Length(L) > 0) and (FATrim(L[High(L)]) <> '') then
      LinesAdd(L, '');
    LinesAdd(L, '[' + NormalizePath(Section) + ']');
    FirstIdx := High(L);
    AfterIdx := Length(L);
  end;

  Found := False;
  for I := FirstIdx + 1 to AfterIdx - 1 do
  begin
    S := L[I];
    T := FATrim(S);
    if T = '' then
      Continue;
    if (T[1] = ';') or (T[1] = '#') then
      Continue;
    Eq := Pos('=', S);
    if Eq > 1 then
      if FASameText(FATrim(Copy(S, 1, Eq - 1)), Key) then
      begin
        L[I] := Copy(S, 1, Eq) + Value;
        Found := True;
        Break;
      end;
  end;

  if not Found then
    LinesInsert(L, AfterIdx, Key + '=' + Value);

  WriteTextUtf8(FileName, LinesToText(L));
  Result := True;
end;

function SetIniSubValue(const FileName, MainSec, SubSec, Key,
  Value: string): Boolean;
var
  FullSec: string;
begin
  if FATrim(SubSec) <> '' then
    FullSec := NormalizePath(MainSec) + '\' + NormalizePath(SubSec)
  else
    FullSec := NormalizePath(MainSec);
  Result := SetIniValue(FileName, FullSec, Key, Value);
end;

function ParamValue(const Name: string; const Def: string = ''): string;
var
  I, Eq: Integer;
  P, S: string;
begin
  Result := Def;
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if StartsWith(P, '/' + Name + '=') or StartsWith(P, '-' + Name + '=') then
    begin
      Eq := Pos('=', P);
      if Eq > 0 then
      begin
        S := Copy(P, Eq + 1, MaxInt);
        if (Length(S) >= 2) and (S[1] = '"') and (S[Length(S)] = '"') then
          S := Copy(S, 2, Length(S) - 2);
        Exit(S);
      end;
    end;
  end;
end;

function LastNonSwitchParam: string;
var
  I: Integer;
  P: string;
begin
  Result := '';
  for I := ParamCount downto 1 do
  begin
    P := ParamStr(I);
    if not(StartsWith(P, '/') or StartsWith(P, '-')) then
    begin
      Result := P;
      Break;
    end;
  end;
  if (Length(Result) >= 2) and (Result[1] = '"') and
    (Result[Length(Result)] = '"') then
    Result := Copy(Result, 2, Length(Result) - 2);
end;

function StrToBoolLoose(const S: string): Boolean;
var
  L: string;
begin
  L := FALowerAscii(FATrim(S));
  Result := (L = '1') or (L = 'true') or (L = 'yes') or (L = 'y');
end;

function ParseSizeToBytes(const S: string): Int64;
const
  MULT_KB = 1024.0;
  MULT_MB = 1048576.0;
  MULT_GB = 1073741824.0;
  MULT_TB = 1099511627776.0;
var
  L, Num: string;
  Mult, V, F: Double;
  V64: Int64;
  Code, I: Integer;
begin
  L := FALowerAscii(FATrim(S));
  Mult := 1;
  Num := L;

  if EndsWith(L, 'tb') then
  begin
    Num := Copy(L, 1, Length(L) - 2);
    Mult := MULT_TB;
  end
  else if EndsWith(L, 'gb') then
  begin
    Num := Copy(L, 1, Length(L) - 2);
    Mult := MULT_GB;
  end
  else if EndsWith(L, 'mb') then
  begin
    Num := Copy(L, 1, Length(L) - 2);
    Mult := MULT_MB;
  end
  else if EndsWith(L, 'kb') then
  begin
    Num := Copy(L, 1, Length(L) - 2);
    Mult := MULT_KB;
  end
  else if EndsWith(L, 'b') then
  begin
    Num := Copy(L, 1, Length(L) - 1);
    Mult := 1;
  end;

  Num := FATrim(Num);
  if StartsWith(Num, '0x') then
  begin
    Val('$' + Copy(Num, 3, MaxInt), V64, Code);
    if Code <> 0 then
      V64 := 0;
    V := V64;
  end
  else
  begin
    // System.Val is locale-independent ('.' only); accept ',' as well,
    // because StrToFloatDef used the current locale decimal separator.
    for I := 1 to Length(Num) do
      if Num[I] = ',' then
        Num[I] := '.';
    Val(Num, V, Code);
    if Code <> 0 then
      V := 0;
  end;

  F := V * Mult;
  if (F >= 9.2E18) or (F <= -9.2E18) then
    raise TFAError.Create('Size value is out of range: ' + S);
  Result := Trunc(F);
end;

procedure WriteOutput(const OutPath, S: string);
begin
  if OutPath = '' then
    Exit;
  WriteTextUtf8(OutPath, S);
end;

procedure PrintShortHelp;
begin
  Writeln('INIExe INI helper with nested sub-sections');
  Writeln('Usage: INIExe.exe <Command> [switches] ["/o=""C:\out.txt"""] "C:\file.ini"');
  Writeln('Try: /? or --LongHelp');
end;

procedure PrintLongHelp;
begin
  Writeln('Commands:');
  Writeln('IsSectionExists /Sec=<Section>');
  Writeln('IsSubSectionExists /MainSec=<Main> /SubSec=<A|B|C>');
  Writeln('IsValueExists /Sec=<Section> /Key=<Key>');
  Writeln('IsSubValueExists /MainSec=<Main> /SubSec=<A|B|C> /Key=<Key>');
  Writeln('ReadString /Sec=<Section> /Key=<Key>');
  Writeln('ReadSubString /MainSec=<Main> /SubSec=<A|B|C> /Key=<Key>');
  Writeln('GetSectionKeysCount /Sec=<Section>');
  Writeln('GetSectionKey /Sec=<Section> /Idx=<N>');
  Writeln('GetSubSectionsCount /MainSec=<Main> [/RootOnly=true]');
  Writeln('GetSubSection /MainSec=<Main> /Idx=<N> [/RootOnly=true]');
  Writeln('GetSubSectionKeysCount /MainSec=<Main> /SubSec=<A|B|C> [/RootOnly=true]');
  Writeln('GetSubSectionKey /MainSec=<Main> /SubSec=<A|B|C> /Idx=<N> [/RootOnly=true]');
  Writeln('CalcTotalDiskSizeByte /MainSec=<Main> /Key=<Key>');
  Writeln('SetString /Sec=<Section> /Key=<Key> /Value=<Value>');
  Writeln('SetSubString /MainSec=<Main> /SubSec=<A|B|C> /Key=<Key> /Value=<Value>');
  Writeln;
  Writeln('Notes: "\" and "|" both accepted as level delimiters. UTF-8 INI expected.');
end;

{ ================================= TSection ================================ }
function TSection.IndexOfName(const Key: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    if FASameText(Names[I], Key) then
      Exit(I);
  Result := -1;
end;

function TSection.GetValue(const Key: string): string;
var
  I: Integer;
begin
  I := IndexOfName(Key);
  if I >= 0 then
    Result := Vals[I]
  else
    Result := '';
end;

procedure TSection.SetValue(const Key, Val: string);
var
  I, N: Integer;
begin
  I := IndexOfName(Key);
  if Val <> '' then
  begin
    if I < 0 then
    begin
      I := Length(Names);
      SetLength(Names, I + 1);
      SetLength(Vals, I + 1);
    end;
    Names[I] := Key;
    Vals[I] := Val;
  end
  else if I >= 0 then
  begin
    for N := I to High(Names) - 1 do
    begin
      Names[N] := Names[N + 1];
      Vals[N] := Vals[N + 1];
    end;
    SetLength(Names, Length(Names) - 1);
    SetLength(Vals, Length(Vals) - 1);
  end;
end;

procedure TSection.AddKeyOrder(const Key: string);
begin
  SetLength(KeysOrder, Length(KeysOrder) + 1);
  KeysOrder[High(KeysOrder)] := Key;
end;

{ ================================== TIniDB ================================= }
destructor TIniDB.Destroy;
begin
  Clear;
  inherited;
end;

procedure TIniDB.Clear;
var
  I: Integer;
begin
  for I := 0 to High(FSecs) do
    FSecs[I].Free;
  SetLength(FSecs, 0);
  SetLength(FNames, 0);
end;

function TIniDB.IndexOfSection(const NormName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FNames) do
    if FASameText(FNames[I], NormName) then
      Exit(I);
  Result := -1;
end;

function TIniDB.EnsureSection(const Name: string): TSection;
var
  Idx, N: Integer;
  NN: string;
begin
  NN := NormalizePath(Name);
  Idx := IndexOfSection(NN);
  if Idx >= 0 then
    Result := FSecs[Idx]
  else
  begin
    Result := TSection.Create;
    N := Length(FNames);
    SetLength(FNames, N + 1);
    SetLength(FSecs, N + 1);
    FNames[N] := NN;
    FSecs[N] := Result;
  end;
end;

procedure TIniDB.LoadFromFile(const FileName: string);
var
  Lines: TStrArr;
  CurSec, Line, Key, Val: string;
  I, EqPos: Integer;
  Sct: TSection;
begin
  if not FAFileExists(FileName) then
    raise TFAError.Create('INI not found: ' + FileName);

  Clear;

  SplitLines(ReadTextUtf8(FileName), Lines);
  CurSec := '';
  for I := 0 to High(Lines) do
  begin
    Line := FATrim(Lines[I]);
    if (Line = '') or StartsWith(Line, ';') or StartsWith(Line, '#') then
      Continue;

    if StartsWith(Line, '[') and EndsWith(Line, ']') then
    begin
      CurSec := NormalizePath(Copy(Line, 2, Length(Line) - 2));
      EnsureSection(CurSec);
    end
    else
    begin
      if CurSec = '' then
        Continue;
      EqPos := Pos('=', Line);
      if EqPos > 0 then
      begin
        Key := FATrim(Copy(Line, 1, EqPos - 1));
        Val := FATrim(Copy(Line, EqPos + 1, MaxInt));
        Sct := EnsureSection(CurSec);
        if Sct.IndexOfName(Key) < 0 then
          Sct.AddKeyOrder(Key);
        Sct.SetValue(Key, Val);
      end;
    end;
  end;
end;

function TIniDB.HasSection(const Sec: string): Boolean;
begin
  Result := IndexOfSection(NormalizePath(Sec)) >= 0;
end;

function TIniDB.HasValue(const Sec, Key: string): Boolean;
var
  Idx: Integer;
begin
  Idx := IndexOfSection(NormalizePath(Sec));
  if Idx < 0 then
    Exit(False);
  Result := FSecs[Idx].IndexOfName(Key) >= 0;
end;

function TIniDB.ReadString(const Sec, Key: string): string;
var
  Idx: Integer;
begin
  Result := '';
  Idx := IndexOfSection(NormalizePath(Sec));
  if Idx < 0 then
    Exit;
  Result := FSecs[Idx].GetValue(Key);
end;

function TIniDB.GetSectionKeysCount(const Sec: string): Integer;
var
  Idx: Integer;
begin
  Idx := IndexOfSection(NormalizePath(Sec));
  if Idx < 0 then
    Exit(0);
  Result := Length(FSecs[Idx].KeysOrder);
end;

function TIniDB.GetSectionKey(const Sec: string; Idx: Integer): string;
var
  sidx: Integer;
begin
  Result := '';
  sidx := IndexOfSection(NormalizePath(Sec));
  if sidx < 0 then
    Exit;
  if (Idx >= 0) and (Idx < Length(FSecs[sidx].KeysOrder)) then
    Result := FSecs[sidx].KeysOrder[Idx];
end;

function TIniDB.GetSubSections(const MainSec: string;
  RootOnly: Boolean): TStrArr;
var
  Root, SecName, Tail, Child: string;
  I, J, P, N: Integer;
  Found: Boolean;
begin
  Root := NormalizePath(MainSec);
  SetLength(Result, 0);
  N := 0;

  for I := 0 to High(FNames) do
  begin
    SecName := FNames[I];

    if Root <> '' then
    begin
      if not StartsWith(SecName, Root + '\') then
        Continue;
    end;

    Tail := Copy(SecName, Length(Root) + 1, MaxInt);
    if (Tail <> '') and StartsWith(Tail, '\') then
      Tail := Copy(Tail, 2, MaxInt);
    if Tail = '' then
      Continue;

    if RootOnly then
    begin
      P := Pos('\', Tail);
      if P > 0 then
        Child := Copy(Tail, 1, P - 1)
      else
        Child := Tail;
    end
    else
      Child := Tail;

    Found := False;
    for J := 0 to N - 1 do
      if FASameText(Result[J], Child) then
      begin
        Found := True;
        Break;
      end;

    if not Found then
    begin
      SetLength(Result, N + 1);
      Result[N] := Child;
      Inc(N);
    end;
  end;
end;

function TIniDB.GetSubSectionsCount(const MainSec: string;
  RootOnly: Boolean): Integer;
begin
  Result := Length(GetSubSections(MainSec, RootOnly));
end;

function TIniDB.GetSubSection(const MainSec: string; Idx: Integer;
  RootOnly: Boolean): string;
var
  Arr: TStrArr;
begin
  Arr := GetSubSections(MainSec, RootOnly);
  if (Idx >= 0) and (Idx < Length(Arr)) then
    Result := Arr[Idx]
  else
    Result := '';
end;

{ ============================== Command Exec =============================== }
function ExecCommand(const DB: TIniDB; const Cmd: string): string;
var
  Sec, MainSec, SubSec, Key: string;
  RootOnly: Boolean;
  Idx, Code: Integer;
  Total: Int64;
  Subs: TStrArr;
  S, Target, V: string;

  function OutBool(B: Boolean): string;
  begin
    if B then
      Result := '1'
    else
      Result := '0';
  end;

begin
  Result := '';

  if FASameText(Cmd, '/?') or FASameText(Cmd, '--help') then
  begin
    Result := 'help';
    Exit;
  end;

  if FASameText(Cmd, '--LongHelp') then
  begin
    Result := 'longhelp';
    Exit;
  end;

  Sec := ParamValue('Sec');
  MainSec := ParamValue('MainSec');
  SubSec := ParamValue('SubSec');
  Key := ParamValue('Key');
  RootOnly := StrToBoolLoose(ParamValue('RootOnly', 'false'));
  Val(ParamValue('Idx', '-1'), Idx, Code);
  if Code <> 0 then
    Idx := -1;

  if FASameText(Cmd, 'IsSectionExists') then
    Result := OutBool(DB.HasSection(Sec))
  else if FASameText(Cmd, 'IsSubSectionExists') then
    Result := OutBool(DB.HasSection(BuildTargetSection(MainSec, SubSec)))
  else if FASameText(Cmd, 'IsValueExists') then
    Result := OutBool(DB.HasValue(Sec, Key))
  else if FASameText(Cmd, 'IsSubValueExists') then
    Result := OutBool(DB.HasValue(BuildTargetSection(MainSec, SubSec), Key))
  else if FASameText(Cmd, 'ReadString') then
    Result := DB.ReadString(Sec, Key)
  else if FASameText(Cmd, 'ReadSubString') then
    Result := DB.ReadString(BuildTargetSection(MainSec, SubSec), Key)
  else if FASameText(Cmd, 'GetSectionKeysCount') then
    Result := FAIntToStr(DB.GetSectionKeysCount(Sec))
  else if FASameText(Cmd, 'GetSectionKey') then
    Result := DB.GetSectionKey(Sec, Idx)
  else if FASameText(Cmd, 'GetSubSectionsCount') then
    Result := FAIntToStr(DB.GetSubSectionsCount(MainSec, RootOnly))
  else if FASameText(Cmd, 'GetSubSection') then
    Result := DB.GetSubSection(MainSec, Idx, RootOnly)
  else if FASameText(Cmd, 'GetSubSectionKeysCount') then
    Result := FAIntToStr
      (DB.GetSectionKeysCount(BuildTargetSection(MainSec, SubSec)))
  else if FASameText(Cmd, 'GetSubSectionKey') then
    Result := DB.GetSectionKey(BuildTargetSection(MainSec, SubSec), Idx)
  else if FASameText(Cmd, 'CalcTotalDiskSizeByte') then
  begin
    Total := 0;
    Subs := DB.GetSubSections(MainSec, False);
    for S in Subs do
    begin
      Target := BuildTargetSection(MainSec, S);
      V := DB.ReadString(Target, Key);
      if V <> '' then
        Inc(Total, ParseSizeToBytes(V));
    end;
    Result := FAIntToStr(Total);
  end

  else if FASameText(Cmd, 'SetString') then
  begin
    Sec := ParamValue('Sec');
    Key := ParamValue('Key');
    V := ParamValue('Value');
    S := LastNonSwitchParam;
    if (Sec = '') or (Key = '') or (V = '') or (S = '') then
      raise TFAError.Create('SetString requires /Sec /Key /Value and ini path');
    if SetIniValue(S, Sec, Key, V) then
      Result := '1'
    else
      Result := '0';
  end
  else if FASameText(Cmd, 'SetSubString') then
  begin
    MainSec := ParamValue('MainSec');
    SubSec := ParamValue('SubSec');
    Key := ParamValue('Key');
    V := ParamValue('Value');
    S := LastNonSwitchParam;
    if (MainSec = '') or (Key = '') or (V = '') or (S = '') then
      raise TFAError.Create
        ('SetSubString requires /MainSec /Key /Value and ini path');
    if SetIniSubValue(S, MainSec, SubSec, Key, V) then
      Result := '1'
    else
      Result := '0';
  end
  else
    raise TFAError.Create('Unknown command: ' + Cmd);
end;

procedure FailExit(const AMsg: string);
var
  OutPath: string;
begin
  Writeln('[error] ' + AMsg);
  OutPath := ParamValue('o');
  if OutPath <> '' then
  begin
    try
      WriteOutput(OutPath, '[error] ' + AMsg);
    except
      // Nothing more can be done; keep exit code 2.
    end;
  end;
  Halt(2);
end;

{ ================================== Main =================================== }
var
  IniPath, OutPath, Cmd, Res: string;
  DB: TIniDB;

begin
  try
    if ParamCount = 0 then
    begin
      PrintShortHelp;
      Halt(1);
    end;

    Cmd := ParamStr(1);

    if FASameText(Cmd, '/?') or FASameText(Cmd, '--help') then
    begin
      PrintShortHelp;
      Halt(0);
    end;

    if FASameText(Cmd, '--LongHelp') then
    begin
      PrintLongHelp;
      Halt(0);
    end;

    OutPath := ParamValue('o');
    IniPath := LastNonSwitchParam;
    if IniPath = '' then
      raise TFAError.Create('INI path is not specified');

    DB := TIniDB.Create;
    try
      DB.LoadFromFile(IniPath);
      Res := ExecCommand(DB, Cmd);
    finally
      DB.Free;
    end;

    if FASameText(Res, 'help') then
      PrintShortHelp
    else if FASameText(Res, 'longhelp') then
      PrintLongHelp
    else
    begin
      Writeln(Res);
      if OutPath <> '' then
        WriteOutput(OutPath, Res);
    end;

    Halt(0);
  except
    on E: TFAError do
      FailExit(E.Msg);
    else
      FailExit('Unhandled exception');
  end;

end.
