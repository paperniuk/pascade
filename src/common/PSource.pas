{ PSource - the source text of the program being compiled.

  Keeps the raw UTF-8 bytes, the line offsets, and answers the questions
  the diagnostics need: which line and column is a byte offset on, how
  many characters is a byte range (columns are counted in characters,
  not bytes, and a tab is one character), and the text of a line. }
unit PSource;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

type
  TSource = class
  private
    FFileName: string;
    FText: string;               // raw bytes, FText[1..Len]
    FLineStart: array of Integer; // 0-based byte offset of each line start
    procedure ScanLines;
  public
    constructor Load(const AFileName: string);
    property FileName: string read FFileName;
    property Text: string read FText;
    function Len: Integer;
    function LineCount: Integer;
    function LineOf(Offset: Integer): Integer;        // 1-based line
    function ColOf(Offset: Integer): Integer;         // 1-based character column
    function CharLen(Offset, ByteCount: Integer): Integer; // characters in a range
    function LineText(Line: Integer): string;         // without the line break
    function Slice(Start, Finish: Integer): string;   // raw byte range
    function ByteAt(Offset: Integer): Integer;        // 0..255, or -1 past the end
    function Utf8LenAt(Offset: Integer): Integer;     // bytes of the char at Offset, 0 if invalid
  end;

var
  Src: TSource; // the source currently being compiled (set once per file)

implementation

constructor TSource.Load(const AFileName: string);
var
  F: File;
  N: Integer;
  Bom: array of Byte;
begin
  inherited Create;
  FFileName := AFileName;
  if not FileExists(AFileName) then
    raise Exception.Create('file not found: ' + AFileName);
  AssignFile(F, AFileName);
  Reset(F, 1);
  try
    SetLength(FText, FileSize(F));
    if Length(FText) > 0 then
      BlockRead(F, FText[1], Length(FText), N);
  finally
    CloseFile(F);
  end;
  // Skip a UTF-8 BOM if present.
  if (Length(FText) >= 3) and (Byte(FText[1]) = $EF)
     and (Byte(FText[2]) = $BB) and (Byte(FText[3]) = $BF) then
    Delete(FText, 1, 3);
  ScanLines;
end;

procedure TSource.ScanLines;
var
  I: Integer;
begin
  SetLength(FLineStart, 1);
  FLineStart[0] := 0;
  for I := 1 to Length(FText) do
    if FText[I] = #10 then
    begin
      SetLength(FLineStart, Length(FLineStart) + 1);
      FLineStart[High(FLineStart)] := I; // offset after the LF
    end;
end;

function TSource.Len: Integer;
begin
  Result := Length(FText);
end;

function TSource.LineCount: Integer;
begin
  Result := Length(FLineStart);
end;

function TSource.LineOf(Offset: Integer): Integer;
var
  Lo, Hi, Mid: Integer;
begin
  if Offset < 0 then
    Offset := 0;
  if Offset > Length(FText) then
    Offset := Length(FText);
  Lo := 0;
  Hi := High(FLineStart);
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if FLineStart[Mid] <= Offset then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  Result := Lo + 1;
end;

function TSource.ColOf(Offset: Integer): Integer;
var
  Start, I: Integer;
begin
  Start := FLineStart[LineOf(Offset) - 1];
  Result := 1;
  for I := Start to Offset - 1 do
    if (Byte(FText[I]) and $C0) <> $80 then // not a continuation byte
      Inc(Result);
end;

function TSource.CharLen(Offset, ByteCount: Integer): Integer;
var
  I, Finish: Integer;
begin
  Finish := Offset + ByteCount;
  if Finish > Length(FText) then
    Finish := Length(FText);
  Result := 0;
  for I := Offset to Finish - 1 do
    if (Byte(FText[I]) and $C0) <> $80 then
      Inc(Result);
  if Result < 1 then
    Result := 1;
end;

function TSource.LineText(Line: Integer): string;
var
  Start, Finish: Integer;
begin
  if (Line < 1) or (Line > LineCount) then
    Exit('');
  Start := FLineStart[Line - 1];
  Finish := Length(FText) + 1;
  if Line < LineCount then
    Finish := FLineStart[Line];
  Result := Copy(FText, Start + 1, Finish - Start);
  { Cut the line break at the end: LF, or CR followed by LF. }
  while (Length(Result) > 0) and
        ((Result[Length(Result)] = #10) or (Result[Length(Result)] = #13)) do
    SetLength(Result, Length(Result) - 1);
end;

function TSource.Slice(Start, Finish: Integer): string;
begin
  if Start < 0 then
    Start := 0;
  if Finish > Length(FText) then
    Finish := Length(FText);
  if Finish <= Start then
    Exit('');
  Result := Copy(FText, Start + 1, Finish - Start);
end;

function TSource.ByteAt(Offset: Integer): Integer;
begin
  if (Offset < 0) or (Offset >= Length(FText)) then
    Result := -1
  else
    Result := Byte(FText[Offset + 1]);
end;

function TSource.Utf8LenAt(Offset: Integer): Integer;
{ Bytes of the UTF-8 character at Offset, or 0 when the byte there is not
  the start of a valid character. }
var
  B0, B1, B2, B3: Integer;
begin
  B0 := ByteAt(Offset);
  if B0 < 0 then
    Exit(0);
  if B0 < $80 then
    Exit(1);
  if (B0 and $E0) = $C0 then
  begin
    B1 := ByteAt(Offset + 1);
    if (B1 and $C0) = $80 then
      Exit(2);
  end
  else if (B0 and $F0) = $E0 then
  begin
    B1 := ByteAt(Offset + 1);
    B2 := ByteAt(Offset + 2);
    if (B1 and $C0) = $80 then
      if (B2 and $C0) = $80 then
        Exit(3);
  end
  else if (B0 and $F8) = $F0 then
  begin
    B1 := ByteAt(Offset + 1);
    B2 := ByteAt(Offset + 2);
    B3 := ByteAt(Offset + 3);
    if (B1 and $C0) = $80 then
      if (B2 and $C0) = $80 then
        if (B3 and $C0) = $80 then
          Exit(4);
  end;
  Result := 0;
end;

end.
