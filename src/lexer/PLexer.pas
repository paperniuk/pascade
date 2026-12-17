{ PLexer - hand-written lexer, one character at a time.

  Works on a byte range of the global source, so it can also lex an
  expression embedded in a string as its own run.
  All byte access goes through BAt, which clamps to the range, so a
  sub-lexer never sees bytes outside its expression.
  Every problem in the input ends with a diagnostic via Die; the lexer
  never crashes on a byte. }
unit PLexer;

{$mode delphi}{$H+}

interface

uses
  SysUtils, PSource, PTokens, PErrors;

type
  TLexer = class
  private
    FPos, FEnd: Integer;       // byte range being lexed
    FAllowStrings: Boolean;
    function BAt(P: Integer): Integer; // byte at P, clamped to the range: -1 outside
    function Cur: Integer;     // byte at FPos, or -1
    procedure SkipSpaceAndComments;
    procedure ReadIdentAndNumber(var Tok: TToken);
    procedure ReadString(var Tok: TToken);
    function CharText(Offset: Integer): string; // one character as text
  public
    constructor Create(ARangeStart, ARangeFinish: Integer; AAllowStrings: Boolean);
    function Next: TToken;
  end;

implementation

constructor TLexer.Create(ARangeStart, ARangeFinish: Integer; AAllowStrings: Boolean);
begin
  inherited Create;
  if (ARangeFinish > Src.Len) or (ARangeFinish < 0) then
    ARangeFinish := Src.Len;
  if ARangeStart > ARangeFinish then
    ARangeStart := ARangeFinish;
  FPos := ARangeStart;
  FEnd := ARangeFinish;
  FAllowStrings := AAllowStrings;
end;

function TLexer.BAt(P: Integer): Integer;
begin
  if (P < 0) or (P >= FEnd) then
    Result := -1
  else
    Result := Src.ByteAt(P);
end;

function TLexer.Cur: Integer;
begin
  Result := BAt(FPos);
end;

function TLexer.CharText(Offset: Integer): string;
var
  N: Integer;
begin
  N := Src.Utf8LenAt(Offset);
  if N < 1 then
    N := 1;
  Result := Src.Slice(Offset, Offset + N);
end;

procedure TLexer.SkipSpaceAndComments;
var
  B: Integer;
  StartPos: Integer;
  Found: Boolean;
begin
  while True do
  begin
    B := Cur;
    if (B = 32) or (B = 9) or (B = 13) or (B = 10) then
    begin
      Inc(FPos);
      Continue;
    end;
    if (B = 47) and (BAt(FPos + 1) = 47) then // //
    begin
      while (FPos < FEnd) and (BAt(FPos) <> 10) do
        Inc(FPos);
      Continue;
    end;
    if B = 123 then // { ... }
    begin
      StartPos := FPos;
      Found := False;
      Inc(FPos);
      while FPos < FEnd do
        if BAt(FPos) = 125 then
        begin
          Inc(FPos);
          Found := True;
          Break;
        end
        else
          Inc(FPos);
      if not Found then
        Die('unterminated comment, expected ''}''', '', StartPos, 1);
      Continue;
    end;
    if (B = 40) and (BAt(FPos + 1) = 42) then // (* ... *)
    begin
      StartPos := FPos;
      Found := False;
      Inc(FPos, 2);
      while FPos < FEnd do
        if (BAt(FPos) = 42) and (BAt(FPos + 1) = 41) then
        begin
          Inc(FPos, 2);
          Found := True;
          Break;
        end
        else
          Inc(FPos);
      if not Found then
        Die('unterminated comment, expected ''*)''', '', StartPos, 2);
      Continue;
    end;
    Break;
  end;
end;

procedure TLexer.ReadIdentAndNumber(var Tok: TToken);
var
  Start, B: Integer;
  IsReal: Boolean;
  S: string;
begin
  Start := FPos;
  if (BAt(FPos) >= 48) and (BAt(FPos) <= 57) then
  begin
    { number }
    repeat
      Inc(FPos);
    until (Cur < 0) or (Cur < 48) or (Cur > 57);
    IsReal := False;
    if Cur = 46 then
      if (BAt(FPos + 1) >= 48) and (BAt(FPos + 1) <= 57) then
      begin
        IsReal := True;
        Inc(FPos); // the dot
        repeat
          Inc(FPos);
        until (Cur < 0) or (Cur < 48) or (Cur > 57);
      end
      else
        Die('invalid number: digits are required on both sides of the dot',
          '', FPos, 1);
    S := Src.Slice(Start, FPos);
    Tok.Offset := Start;
    Tok.Len := FPos - Start;
    Tok.Name := S;
    if IsReal then
    begin
      Tok.Kind := tkReal;
      if not TryStrToFloat(S, Tok.RealVal) then
        Die('invalid number ''' + S + '''', '', Start, Tok.Len);
    end
    else
    begin
      Tok.Kind := tkInt;
      if not TryStrToInt64(S, Tok.IntVal) then
        Die('integer constant ''' + S + ''' is too large', '', Start, Tok.Len);
    end;
    Exit;
  end;

  { identifier or keyword }
  repeat
    Inc(FPos);
    B := Cur;
  until (B < 0) or (not ((B in [48..57]) or ((B in [65..90]) or (B in [97..122])) or (B = 95)));
  S := Src.Slice(Start, FPos);
  Tok.Kind := KeywordKind(S);
  Tok.Name := S;
  Tok.Offset := Start;
  Tok.Len := FPos - Start;
end;

procedure TLexer.ReadString(var Tok: TToken);
{ Strings are single-quoted and stay on one line. Two quotes are a quote
  inside the string; doubled braces are literal braces; a single opening
  brace starts interpolation. The token carries the parts; the
  expressions are parsed later from their byte range, with positions
  pointing into the original file. }
var
  Start, BraceStart, ExprStart, I, Clen: Integer;
  B: Integer;
  Text: string;
  Seg: TSeg;

  procedure PushText;
  begin
    { Always pushes, even when empty: the token then keeps the invariant
      "len(Segs texts) = len(expr segs) + 1", texts before and between
      expressions. }
    Seg.Kind := skText;
    Seg.Text := Text;
    Seg.Start := -1;
    Seg.Finish := -1;
    SetLength(Tok.Segs, Length(Tok.Segs) + 1);
    Tok.Segs[High(Tok.Segs)] := Seg;
    Text := '';
  end;

begin
  Start := FPos;
  Inc(FPos); // opening quote
  SetLength(Tok.Segs, 0);
  Text := '';

  while True do
  begin
    B := Cur;
    if (B < 0) or (B = 10) or (B = 13) then
      Die('unterminated string, expected a closing quote', '', Start, 1);
    if B = 39 then // '
    begin
      if BAt(FPos + 1) = 39 then
      begin
        Text := Text + '''';
        Inc(FPos, 2);
        Continue;
      end;
      Inc(FPos); // closing quote
      Break;
    end;
    if B = 123 then // {
    begin
      if BAt(FPos + 1) = 123 then
      begin
        Text := Text + '{';
        Inc(FPos, 2);
        Continue;
      end;
      { Interpolation: scan to the matching closing brace; expressions
        contain no nested braces. }
      BraceStart := FPos;
      ExprStart := FPos + 1;
      I := ExprStart;
      while (I < FEnd) and (BAt(I) <> 125) and (BAt(I) <> 10) do
        Inc(I);
      if (I >= FEnd) or (BAt(I) <> 125) then
        Die('unterminated {…} inside the string, expected ''}''', '',
          BraceStart, 1);
      PushText;
      Seg.Kind := skExpr;
      Seg.Text := '';
      Seg.Start := ExprStart;
      Seg.Finish := I;
      SetLength(Tok.Segs, Length(Tok.Segs) + 1);
      Tok.Segs[High(Tok.Segs)] := Seg;
      FPos := I + 1;
      Continue;
    end;
    if B = 125 then // }
    begin
      Text := Text + '}'; // }} is an escaped }, a lone } is literal too
      Inc(FPos);
      if BAt(FPos) = 125 then
        Inc(FPos);
      Continue;
    end;
    { Any other character: copy one UTF-8 character. }
    Clen := Src.Utf8LenAt(FPos);
    if Clen < 1 then
      Die('invalid UTF-8 byte in string', '', FPos, 1);
    Text := Text + Src.Slice(FPos, FPos + Clen);
    Inc(FPos, Clen);
  end;
  PushText;

  Tok.Kind := tkString;
  Tok.Offset := Start;
  Tok.Len := FPos - Start;
  Tok.Name := Src.Slice(Start, FPos);
end;

function TLexer.Next: TToken;
var
  B: Integer;
begin
  SetLength(Result.Segs, 0);
  Result.Name := '';
  Result.Kind := tkEOF;
  Result.IntVal := 0;
  Result.RealVal := 0;
  SkipSpaceAndComments;
  Result.Offset := FPos;
  B := Cur;
  if B < 0 then
  begin
    Result.Kind := tkEOF;
    Result.Len := 0;
    Exit;
  end;

  if (B in [65..90]) or (B in [97..122]) or (B = 95)
     or (B in [48..57]) then
  begin
    ReadIdentAndNumber(Result);
    Exit;
  end;

  if B = 39 then
  begin
    if not FAllowStrings then
      Die('string literals are not allowed inside {…}; put the value ' +
        'into a variable first', '', FPos, 1);
    ReadString(Result);
    Exit;
  end;

  { Not a character we accept: invalid UTF-8 or an unexpected symbol. }
  Inc(FPos);
  Result.Len := 1;
  case B of
    40: Result.Kind := tkLParen;   // (
    41: Result.Kind := tkRParen;   // )
    91: Result.Kind := tkLBrack;   // [
    93: Result.Kind := tkRBrack;   // ]
    44: Result.Kind := tkComma;    // ,
    59: Result.Kind := tkSemi;     // ;
    43: Result.Kind := tkPlus;     // +
    45: Result.Kind := tkMinus;    // -
    42: Result.Kind := tkStar;     // *
    47: Result.Kind := tkSlash;    // /
    46: Result.Kind := tkDot;      // .
    58:                            // : or :=
      if Cur = 61 then
      begin
        Inc(FPos);
        Inc(Result.Len);
        Result.Kind := tkAssign;
      end
      else
        Result.Kind := tkColon;
    61: Result.Kind := tkEq;       // =
    60:                            // < or <= or <>
      if Cur = 62 then
      begin
        Inc(FPos);
        Inc(Result.Len);
        Result.Kind := tkNe;
      end
      else if Cur = 61 then
      begin
        Inc(FPos);
        Inc(Result.Len);
        Result.Kind := tkLe;
      end
      else
        Result.Kind := tkLt;
    62:                            // > or >=
      if Cur = 61 then
      begin
        Inc(FPos);
        Inc(Result.Len);
        Result.Kind := tkGe;
      end
      else
        Result.Kind := tkGt;
  else
    begin
      Dec(FPos);
      if (B and $C0) = $80 then
        Die('invalid UTF-8 byte', '', FPos, 1);
      if (B >= 128) and (Src.Utf8LenAt(FPos) < 1) then
        Die('invalid UTF-8 byte', '', FPos, 1);
      Die('unexpected character ''' + CharText(FPos) + '''', '', FPos, 1);
    end;
  end;
  Result.Name := Src.Slice(Result.Offset, Result.Offset + Result.Len);
end;

end.
