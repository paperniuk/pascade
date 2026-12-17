{ shared code-generation state and helpers: the output
  string, Emit and indentation, name mangling, string and number
  literals, default values, colour and alignment maps. }
unit PGenCore;
{$mode delphi}{$H+}
interface
uses SysUtils, PSource, PAst, PTypes;

var
  Out: string;    // the generated text
  Ind: Integer;   // current indentation, in spaces

procedure Emit(const S: string);
procedure Indent;
procedure Unindent;
function JName(const S: string): string;
function QJs(const S: string): string;
function RealLit(X: Double): string;
function LineOf(N: TNode): Integer;
function GenDefault(T: PType): string;
function TypeSig(T: PType): string;
function ColorJs(const Name: string): string;
function AlignJs(const Name: string): string;
procedure EmitBlank;
implementation

procedure Emit(const S: string);
begin
  Out := Out + StringOfChar(' ', Ind) + S + #10;
end;

procedure EmitBlank;
begin
  Out := Out + #10;
end;

procedure Indent;
begin
  Inc(Ind, 2);
end;

procedure Unindent;
begin
  Dec(Ind, 2);
end;

function JName(const S: string): string;
{ Count -> $count }
begin
  Result := '$' + LowerCase(S);
end;

function QJs(const S: string): string;
{ A JavaScript single-quoted string literal. '</' becomes '<\/' so the
  bundle can live inside a <script> tag. }
var
  I: Integer;
  C: Char;
  B: Integer;
begin
  Result := '''';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    B := Ord(C);
    case C of
      '\': Result := Result + '\\';
      '''': Result := Result + '\''';
      #10: Result := Result + '\n';
      #13: Result := Result + '\r';
      #9: Result := Result + '\t';
    else
      if (B < 32) or (B = 127) then
        { JavaScript needs four hex digits, not two }
        Result := Result + '\u' + IntToHex(B, 4)
      else
        Result := Result + C;
    end;
  end;
  Result := Result + '''';
  { A script tag ends at "</", so that sequence must not appear
    literally; a backslash before the slash is invisible to JavaScript
    and keeps the file safe inside <script>. In Pascal a single
    backslash in a literal is written as one backslash. }
  Result := StringReplace(Result, '</', '<\/', [rfReplaceAll]);
end;

function RealLit(X: Double): string;
{ The shortest of 15/16/17 significant digits that reads back as the
  same number, so 3.14 stays 3.14. }
var
  P: Integer;
  S, Fmt: string;
  T: Double;
begin
  for P := 15 to 17 do
  begin
    Fmt := Format('%%.%dg', [P]);
    S := Format(Fmt, [X]);
    if TryStrToFloat(S, T) and (T = X) then
      Exit(S);
  end;
  Result := FloatToStr(X);
end;

function LineOf(N: TNode): Integer;
begin
  Result := Src.LineOf(N.Offset);
end;

function KindTag(T: PType): string;
{ The type name the runtime uses to validate a restored state value. }
begin
  if T = nil then
    Exit('any');
  case T.Kind of
    tnkInteger: Result := 'integer';
    tnkReal: Result := 'real';
    tnkBoolean: Result := 'boolean';
    tnkString: Result := 'string';
    tnkArray: Result := 'array';
    tnkRecord: Result := 'record';
    tnkEnum: Result := 'enum';
  else
    Result := 'any';
  end;
end;

function TypeSig(T: PType): string;
{ A complete description of a type, used as the state signature.
  'array of record(Title: String; Done: Boolean)'. When the signature
  changes, the saved state no longer matches and the initial values
  are used (SPEC section 8). }
var
  I: Integer;
begin
  if T = nil then
    Exit('any');
  case T.Kind of
    tnkArray:
      Result := 'array of ' + TypeSig(T.Elem);
    tnkRecord:
      begin
        Result := 'record(';
        for I := 0 to High(T.FieldNames) do
        begin
          if I > 0 then
            Result := Result + '; ';
          Result := Result + T.FieldNames[I] + ': ' +
            TypeSig(T.FieldTypes[I]);
        end;
        Result := Result + ')';
      end;
  else
    Result := T.Name; // Integer, Real, Boolean, String, TColor, ...
  end;
end;

const
  { Pleasant shades for the built-in colors (SPEC 6.3: not raw CSS). }
  ColorNames: array[0..11] of string = ('Black', 'White', 'Gray',
    'LightGray', 'Red', 'Green', 'Blue', 'Orange', 'Yellow', 'Purple',
    'Pink', 'Teal');
  ColorHex: array[0..11] of string = ('#212529', '#ffffff', '#868e96',
    '#e9ecef', '#e03131', '#2f9e44', '#1971c2', '#e8590c', '#f08c00',
    '#9c36b5', '#e64980', '#0c8599');

function ColorJs(const Name: string): string;
var
  I: Integer;
begin
  for I := 0 to High(ColorNames) do
    if SameText(ColorNames[I], Name) then
      Exit(QJs(ColorHex[I]));
  Result := QJs(Name); // should not happen after the checker
end;

function AlignJs(const Name: string): string;
{ TAlign constants become CSS values at compile time. }
begin
  if SameText(Name, 'AtStart') then
    Result := 'flex-start'
  else if SameText(Name, 'Centered') then
    Result := 'center'
  else if SameText(Name, 'AtEnd') then
    Result := 'flex-end'
  else if SameText(Name, 'Stretched') then
    Result := 'stretch'
  else if SameText(Name, 'SpaceBetween') then
    Result := 'space-between'
  else
    Result := 'flex-start';
end;

function GenDefault(T: PType): string;
{ The default value of a type as JavaScript. }
var
  I: Integer;
begin
  if T = nil then
    Exit('undefined');
  case T.Kind of
    tnkInteger, tnkReal: Result := '0';
    tnkBoolean: Result := 'false';
    tnkString: Result := QJs('');
    tnkEnum:
      if Length(T.EnumValues) > 0 then
        Result := QJs(T.EnumValues[0])
      else
        Result := QJs('');
    tnkArray:
      Result := '[]';
    tnkRecord:
      begin
        Result := '{';
        for I := 0 to High(T.FieldNames) do
        begin
          if I > 0 then
            Result := Result + ', ';
          Result := Result + '$' + LowerCase(T.FieldNames[I]) + ': ' +
            GenDefault(T.FieldTypes[I]);
        end;
        Result := Result + '}';
      end;
  else
    Result := 'undefined';
  end;
end;

end.
