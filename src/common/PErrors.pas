{ PErrors - diagnostics: the error format, fatal vs collected errors and
  the "did you mean" hint (Levenshtein distance).

  A diagnostic looks like this:

    todo.pcd:12:3: error: unknown variable 'Cuont'
       12 |   Cuont := Count + 1;
         |   ^^^^^
    hint: did you mean 'Count'?

  The lexer and the parser stop at the first error (they call Die).
  The checker collects errors (Diagnose) until the limit is reached. }
unit PErrors;

{$mode delphi}{$H+}

interface

uses
  SysUtils, PSource;

type
  ECompileError = class(Exception);

const
  MaxErrors = 20;

var
  ErrorCount: Integer; // errors reported so far
  DiagText: string;    // the same diagnostics as text, for the serve
                       // overlay; filled by Diagnose and Note, cleared
                       // by ResetDiags

procedure ResetDiags;
{ Clears the counter and the captured text; called once per compile. }

procedure Diagnose(const Msg, Hint: string; Offset, Len: Integer);
{ Reports one error to stderr. Does not stop the compilation. }

procedure Note(const Msg, Hint: string; Offset, Len: Integer);
{ Reports one note to stderr. Does not change ErrorCount. }

procedure Die(const Msg, Hint: string; Offset, Len: Integer);
{ Reports one diagnostic and raises ECompileError to stop everything. }

procedure CheckErrorLimit;
{ Raises when too many errors were collected. Call after Diagnose. }

function LevDistance(const A, B: string): Integer;

function DidYouMean(const Name: string; const Candidates: array of string): string;
{ The closest candidate within distance 2, or ''. }

implementation

procedure ResetDiags;
begin
  ErrorCount := 0;
  DiagText := '';
end;

function LevDistance(const A, B: string): Integer;
{ Classic dynamic programming with two reused rows. Counts characters. }
var
  I, J, D: Integer;
  Prev, Cur: array of Integer;
begin
  if Abs(Length(A) - Length(B)) > 2 then
    Exit(99);
  SetLength(Prev, Length(B) + 1);
  SetLength(Cur, Length(B) + 1);
  for J := 0 to Length(B) do
    Prev[J] := J;
  for I := 1 to Length(A) do
  begin
    Cur[0] := I;
    for J := 1 to Length(B) do
    begin
      if A[I] = B[J] then
        D := Prev[J - 1]
      else
        D := Prev[J - 1] + 1;
      if Prev[J] + 1 < D then
        D := Prev[J] + 1;
      if Cur[J - 1] + 1 < D then
        D := Cur[J - 1] + 1;
      Cur[J] := D;
    end;
    for J := 0 to Length(B) do
      Prev[J] := Cur[J];
  end;
  Result := Prev[Length(B)];
end;

function DidYouMean(const Name: string; const Candidates: array of string): string;
var
  I, D, Best: Integer;
begin
  Result := '';
  Best := 99;
  for I := 0 to High(Candidates) do
  begin
    if SameText(Candidates[I], Name) then
      Exit(''); // exact match exists, no hint needed
    D := LevDistance(LowerCase(Name), LowerCase(Candidates[I]));
    if (D < Best) and (D <= 2) then
    begin
      Best := D;
      Result := Candidates[I];
    end;
  end;
end;

procedure ReportDiag(const Word, Msg, Hint: string;
  Offset, Len: Integer);
var
  Line, Col, Width, Carets: Integer;
  Text, Marks, LineStr, Pad, T: string;
begin
  Line := Src.LineOf(Offset);
  Col := Src.ColOf(Offset);
  Text := Src.LineText(Line);
  Width := Length(IntToStr(Src.LineCount));
  if Width < 5 then
    Width := 5; // SPEC section 9 aligns the line number in five columns
  LineStr := IntToStr(Line);
  Pad := StringOfChar(' ', Width - Length(LineStr));
  Carets := Src.CharLen(Offset, Len);
  Marks := StringOfChar('^', Carets);
  T := Format('%s:%d:%d: %s: %s',
    [Src.FileName, Line, Col, Word, Msg]) + #10;
  T := T + Pad + LineStr + ' | ' + Text + #10;
  T := T + StringOfChar(' ', Width) + ' | ' +
    StringOfChar(' ', Col - 1) + Marks;
  if Hint <> '' then
    T := T + #10 + 'hint: ' + Hint;
  Write(StdErr, T);
  Write(StdErr, #10);
  Flush(StdErr);
  DiagText := DiagText + T + #10;
end;

procedure Diagnose(const Msg, Hint: string; Offset, Len: Integer);
begin
  Inc(ErrorCount);
  ReportDiag('error', Msg, Hint, Offset, Len);
end;

procedure Note(const Msg, Hint: string; Offset, Len: Integer);
begin
  ReportDiag('note', Msg, Hint, Offset, Len);
end;

procedure Die(const Msg, Hint: string; Offset, Len: Integer);
begin
  Diagnose(Msg, Hint, Offset, Len);
  raise ECompileError.Create('compilation stopped');
end;

procedure CheckErrorLimit;
{ Raises when too many errors were collected; the message is printed
  once, because the raise leaves the checking for good. }
begin
  if ErrorCount >= MaxErrors then
  begin
    WriteLn(StdErr, 'error: too many errors, stopping');
    raise ECompileError.Create('too many errors');
  end;
end;

end.
