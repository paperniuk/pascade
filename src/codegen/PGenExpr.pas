{ expression code generation: literals, operators, chains,
  calls to user routines and built-ins, record and array literals,
  Input bindings and assignment targets. }
unit PGenExpr;
{$mode delphi}{$H+}
interface
uses PGenCore, PAst, PTypes, PBuiltins, SysUtils;

function GenExpr(N: TNode): string;
function GenValue(N: TNode): string;
function GenArgs(N: TNode; CopyArgs: Boolean = False): string;
function GenSetTarget(N: TNode): string;
function GenBindingGet(N: TNode): string;
function GenBindingSet(N: TNode; const V: string): string;
implementation
{ ------------------------------------------------------------------ }
{ expressions                                                         }

function GenArgs(N: TNode; CopyArgs: Boolean = False): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(N.Kids) do
  begin
    if I > 0 then
      Result := Result + ', ';
    if CopyArgs then
      Result := Result + GenValue(N.Kids[I])
    else
      Result := Result + GenExpr(N.Kids[I]);
  end;
end;

function GenCallExpr(N: TNode): string;
{ A user routine becomes $name(...); a built-in becomes a runtime
  helper. The risky helpers get the line number. }
var
  BF: TBuiltinFunc;
  L: Integer;
  A0, A1, A2: string;
begin
  BF := FindBuiltinFunc(N.Name);
  if BF.Name = '' then
    Exit(JName(N.Name) + '(' + GenArgs(N, True) + ')');
  L := LineOf(N);
  A0 := GenExpr(N.Kids[0]);
  if Length(N.Kids) > 1 then
    A1 := GenExpr(N.Kids[1]);
  if Length(N.Kids) > 2 then
    A2 := GenExpr(N.Kids[2]);
  if SameText(BF.Name, 'Length') then
    Result := '__len(' + A0 + ')'
  else if SameText(BF.Name, 'Upper') then
    Result := '__upper(' + A0 + ')'
  else if SameText(BF.Name, 'Lower') then
    Result := '__lower(' + A0 + ')'
  else if SameText(BF.Name, 'Trim') then
    Result := '__trim(' + A0 + ')'
  else if SameText(BF.Name, 'Copy') then
    Result := '__copystr(' + A0 + ', ' + A1 + ', ' + A2 + ')'
  else if SameText(BF.Name, 'Pos') then
    Result := '__pos(' + A0 + ', ' + A1 + ')'
  else if SameText(BF.Name, 'StrToIntDef') then
    Result := '__stoi(' + A0 + ', ' + A1 + ')'
  else if SameText(BF.Name, 'StrToFloatDef') then
    Result := '__stof(' + A0 + ', ' + A1 + ')'
  else if SameText(BF.Name, 'Round') then
    Result := '__round(' + A0 + ')'
  else if SameText(BF.Name, 'Trunc') then
    Result := '__trunc(' + A0 + ')'
  else if SameText(BF.Name, 'Abs') then
    Result := '__abs(' + A0 + ')'
  else if SameText(BF.Name, 'Min') then
    Result := '__min(' + A0 + ', ' + A1 + ')'
  else if SameText(BF.Name, 'Max') then
    Result := '__max(' + A0 + ', ' + A1 + ')'
  else if SameText(BF.Name, 'Sqrt') then
    Result := '__sqrt(' + A0 + ', ' + IntToStr(L) + ')'
  else if SameText(BF.Name, 'Append') then
    Result := '__push(' + A0 + ', ' + GenValue(N.Kids[1]) + ')'
  else if SameText(BF.Name, 'Remove') then
    Result := '__remove(' + A0 + ', ' + A1 + ', ' + IntToStr(L) + ')'
  else if SameText(BF.Name, 'Clear') then
    Result := '__clear(' + A0 + ')'
  else
    Result := JName(N.Name) + '(' + GenArgs(N, True) + ')';
end;

function FreshLiteral(N: TNode): Boolean;
{ A freshly built value needs no copy: it is new data anyway. }
begin
  Result := N.Kind in [nkArrayLit, nkRecordInit];
end;

function GenValue(N: TNode): string;
{ The expression for N. The language copies composite values wherever
  they are stored or passed (SPEC 5.2): assignment, declarations,
  arguments, record fields, array elements, Append, Exit, events.
  A fresh literal is new data, so it is passed as it is. }
begin
  Result := GenExpr(N);
  if (N.Ty <> nil) and IsComposite(N.Ty) and not FreshLiteral(N) then
    Result := '__copy(' + Result + ')';
end;

function GenRecordInit(N: TNode): string;
{ Every field of the record is emitted: the value given, or the
  default. The order follows the type, so the output is stable. }
var
  I, J, Idx: Integer;
begin
  Result := '{';
  for I := 0 to High(N.Ty.FieldNames) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + '$' + LowerCase(N.Ty.FieldNames[I]) + ': ';
    Idx := -1;
    for J := 0 to High(N.Names) do
      if SameText(N.Names[J], N.Ty.FieldNames[I]) then
        Idx := J;
    if Idx >= 0 then
      Result := Result + GenValue(N.Kids[Idx])
    else
      Result := Result + GenDefault(N.Ty.FieldTypes[I]);
  end;
  Result := Result + '}';
end;

function GenExpr(N: TNode): string;
var
  I, L: Integer;
  S, Op: string;
begin
  case N.Kind of
    nkInt:
      Result := IntToStr(N.IntVal);

    nkReal:
      Result := RealLit(N.RealVal);

    nkBool:
      if SameText(N.Name, 'true') then
        Result := 'true'
      else
        Result := 'false';

    nkStr:
      begin
        { parts and interpolated expressions: 'a' + __fmt(e) + 'b' }
        if High(N.Kids) < 0 then
          Result := QJs(N.Strs[0])
        else
        begin
          Result := QJs(N.Strs[0]);
          for I := 0 to High(N.Kids) do
          begin
            Result := Result + ' + __fmt(' + GenExpr(N.Kids[I]) + ')';
            if (I + 1 <= High(N.Strs)) and (N.Strs[I + 1] <> '') then
              Result := Result + ' + ' + QJs(N.Strs[I + 1]);
          end;
        end;
      end;

    nkIdent:
      if (N.Ty <> nil) and (N.Ty.Kind = tnkEnum) then
        Result := QJs(N.Name) // an enum constant: Red, Centered, ...
      else
        Result := JName(N.Name);

    nkArrayLit:
      begin
        Result := '[';
        for I := 0 to High(N.Kids) do
        begin
          if I > 0 then
            Result := Result + ', ';
          Result := Result + GenValue(N.Kids[I]);
        end;
        Result := Result + ']';
      end;

    nkBin:
      begin
        Op := LowerCase(N.Name);
        L := LineOf(N);
        S := GenExpr(N.Kids[0]);
        if Op = '+' then
          Result := '(' + S + ' + ' + GenExpr(N.Kids[1]) + ')'
        else if Op = '-' then
          Result := '(' + S + ' - ' + GenExpr(N.Kids[1]) + ')'
        else if Op = '*' then
          Result := '(' + S + ' * ' + GenExpr(N.Kids[1]) + ')'
        else if Op = '/' then
          Result := '__div(' + S + ', ' + GenExpr(N.Kids[1]) + ', ' + IntToStr(L) + ')'
        else if Op = 'div' then
          Result := '__idiv(' + S + ', ' + GenExpr(N.Kids[1]) + ', ' + IntToStr(L) + ')'
        else if Op = 'mod' then
          Result := '__imod(' + S + ', ' + GenExpr(N.Kids[1]) + ', ' + IntToStr(L) + ')'
        else if Op = '=' then
          Result := '(' + S + ' === ' + GenExpr(N.Kids[1]) + ')'
        else if Op = '<>' then
          Result := '(' + S + ' !== ' + GenExpr(N.Kids[1]) + ')'
        else if (Op = '<') or (Op = '<=') or (Op = '>') or (Op = '>=') then
          Result := '(' + S + ' ' + Op + ' ' + GenExpr(N.Kids[1]) + ')'
        else if Op = 'and' then
          Result := '(' + S + ' && ' + GenExpr(N.Kids[1]) + ')'
        else if Op = 'or' then
          Result := '(' + S + ' || ' + GenExpr(N.Kids[1]) + ')'
        else
          Result := 'undefined'; // unreachable after the checker
      end;

    nkNot:
      Result := '(!' + GenExpr(N.Kids[0]) + ')';

    nkNeg:
      Result := '(-' + GenExpr(N.Kids[0]) + ')';

    nkChain:
      begin
        { Every operand is evaluated exactly once, left to right, into
          a temporary; the parser guaranteed one direction. }
        S := '(() => { ';
        for I := 0 to High(N.Kids) do
          S := S + 'const __c' + IntToStr(I) + ' = ' +
            GenExpr(N.Kids[I]) + '; ';
        S := S + 'return ';
        for I := 0 to High(N.Kids) - 1 do
        begin
          if I > 0 then
            S := S + ' && ';
          S := S + '(__c' + IntToStr(I) + ' ' + N.Strs[I] + ' __c' +
            IntToStr(I + 1) + ')';
        end;
        Result := S + '; })()';
      end;

    nkIfExpr:
      Result := '(' + GenExpr(N.Kids[0]) + ' ? ' + GenExpr(N.Kids[1]) +
        ' : ' + GenExpr(N.Kids[2]) + ')';

    nkCall:
      Result := GenCallExpr(N);

    nkIndex:
      Result := '__at(' + GenExpr(N.Kids[0]) + ', ' + GenExpr(N.Kids[1]) +
        ', ' + IntToStr(LineOf(N)) + ')';

    nkFieldAcc:
      Result := '(' + GenExpr(N.Kids[0]) + '.$' + LowerCase(N.Name) + ')';

    nkRecordInit:
      Result := GenRecordInit(N);

  else
    Result := 'undefined'; // unreachable after the checker
  end;
end;

function GenSetTarget(N: TNode): string;
{ The JavaScript place an assignment writes to, without the value. }
begin
  case N.Kind of
    nkIdent:
      Result := JName(N.Name);
    nkFieldAcc:
      Result := GenSetTarget(N.Kids[0]) + '.$' + LowerCase(N.Name);
    nkIndex:
      Result := '__at(' + GenExpr(N.Kids[0]) + ', ' + GenExpr(N.Kids[1]) +
        ', ' + IntToStr(LineOf(N)) + ')';
  else
    Result := 'undefined';
  end;
end;

function GenBindingGet(N: TNode): string;
{ Reads an Input binding: Input Draft, Input Todos[I].Title. }
begin
  case N.Kind of
    nkIdent:
      Result := JName(N.Name);
    nkFieldAcc:
      Result := '(' + GenBindingGet(N.Kids[0]) + '.$' + LowerCase(N.Name) + ')';
    nkIndex:
      Result := '__at(' + GenBindingGet(N.Kids[0]) + ', ' +
        GenExpr(N.Kids[1]) + ', ' + IntToStr(LineOf(N)) + ')';
  else
    Result := 'undefined';
  end;
end;

function GenBindingSet(N: TNode; const V: string): string;
{ Writes an Input binding; v is the new value. }
begin
  if N.Kind = nkIndex then
    Result := '__aset(' + GenExpr(N.Kids[0]) + ', ' + GenExpr(N.Kids[1]) +
      ', ' + V + ', ' + IntToStr(LineOf(N)) + ');'
  else
    Result := GenSetTarget(N) + ' = ' + V + ';';
end;

end.
