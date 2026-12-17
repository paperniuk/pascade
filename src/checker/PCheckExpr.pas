{ expressions: the dispatcher CheckExpr and one function
  per kind of expression node. }
unit PCheckExpr;
{$mode delphi}{$H+}
interface
uses PCheckCore, PCheckTypes, PCheckCalls, PAst, PTypes, PBuiltins, SysUtils;

function CheckExpr(N: TNode; Ctx: PType): PType;

implementation
{ ------------------------------------------------------------------ }
{ expressions                                                         }

function CheckIdent(N: TNode): PType;
var
  Sym: TSym;
  EC: TEnumConstInfo;
begin
  Result := nil;

  { enum constants: Red, Centered, Primary, ... }
  EC := FindEnumConst(N.Name);
  if EC.Name <> '' then
    Exit(BuiltinType(EC.TypeName));

  if not Lookup(N.Name, Sym) then
  begin
    ErrUnknown(N, 'unknown variable ''' + N.Name + '''', VisibleNames);
    Exit;
  end;

  case Sym.Kind of
    sVar, sConst, sParam, sLoopVar, sResult:
      begin
        if FInGlobalInit and (Sym.Owner = nil) and not Sym.Declared then
        begin
          ErrAtHint(N, 'cannot use ''' + Sym.Disp + '''' +
            ' in an initial value: it is declared later',
            'initial values may only use data declared above');
          Exit;
        end;
        if Sym.Ty = nil then
          Exit; // the declaration already reported an error
        Result := Sym.Ty;
      end;

    sRoutine:
      if CountParams(Sym.Node) = 0 then
      begin
        { A routine without parameters can be called without
          parentheses: rewrite the identifier into a call. }
        N.Kind := nkCall;
        N.Strs += ['bare'];
        Result := CheckCallExpr(N, True);
      end
      else
        ErrAtHint(N, '''' + Sym.Disp + ''' is a routine and must be called',
          'write ' + Sym.Disp + '(...)');

    sComponent:
      ErrAtHint(N, 'component ''' + N.Name + ''' cannot be used as a value',
        'components are used in a view');

    sType:
      ErrAtHint(N, '''' + N.Name + ''' is a type, not a value', '');
  else
    ;
  end;
end;

function CheckBinOp(N: TNode): PType;
var
  Op: string;
  L, R: PType;
  Other: PType;
begin
  L := CheckExpr(N.Kids[0], nil);
  R := CheckExpr(N.Kids[1], nil);
  Op := LowerCase(N.Name);
  Result := nil;
  if (L = nil) or (R = nil) then
    Exit;

  if Op = '+' then
  begin
    if (L.Kind = tnkString) and (R.Kind = tnkString) then
      Result := TyString
    else if IsNumeric(L) and IsNumeric(R) then
      Result := UnifyNum(L, R)
    else if (L.Kind = tnkString) or (R.Kind = tnkString) then
    begin
      if L.Kind = tnkString then
        Other := R
      else
        Other := L;
      ErrAtHint(N, 'operator + cannot join a string and ' +
        AnA(TypeNameOf(Other)), 'use interpolation instead: write ''A{x}''');
    end
    else
      ErrAtHint(N, 'operator + is not defined for ' + TypeNameOf(L) +
        ' and ' + TypeNameOf(R), '');
    Exit;
  end;

  if (Op = '-') or (Op = '*') then
  begin
    if IsNumeric(L) and IsNumeric(R) then
      Result := UnifyNum(L, R)
    else
      ErrAtHint(N, 'operator ' + Op + ' is only for numbers, got ' +
        TypeNameOf(L) + ' and ' + TypeNameOf(R), '');
    Exit;
  end;

  if Op = '/' then
  begin
    if IsNumeric(L) and IsNumeric(R) then
      Result := TyReal
    else
      ErrAtHint(N, 'operator / is only for numbers, got ' + TypeNameOf(L) +
        ' and ' + TypeNameOf(R), 'div and mod work on Integer only');
    Exit;
  end;

  if (Op = 'div') or (Op = 'mod') then
  begin
    if IsInteger(L) and IsInteger(R) then
      Result := TyInteger
    else if IsNumeric(L) or IsNumeric(R) then
      ErrAtHint(N, 'div and mod work only with Integer',
        'use / for Real division')
    else
      ErrAtHint(N, 'div and mod work only with Integer, got ' +
        TypeNameOf(L) + ' and ' + TypeNameOf(R), '');
    Exit;
  end;

  if (Op = '=') or (Op = '<>') then
  begin
    if (IsNumeric(L) and IsNumeric(R)) or
       ((L.Kind = tnkString) and (R.Kind = tnkString)) or
       ((L.Kind = tnkBoolean) and (R.Kind = tnkBoolean)) or
       ((L.Kind = tnkEnum) and (R.Kind = tnkEnum) and TypesEqual(L, R)) then
      Result := TyBoolean
    else if IsComposite(L) or IsComposite(R) then
      ErrAtHint(N, 'arrays and records cannot be compared',
        'compare their fields instead')
    else
      ErrAtHint(N, 'cannot compare ' + TypeNameOf(L) + ' with ' +
        TypeNameOf(R), '');
    Exit;
  end;

  if IsRelOp(Op) then
  begin
    if (IsNumeric(L) and IsNumeric(R)) or
       ((L.Kind = tnkString) and (R.Kind = tnkString)) then
      Result := TyBoolean
    else
      ErrAtHint(N, 'operator ' + Op + ' works for numbers and strings, got ' +
        TypeNameOf(L) + ' and ' + TypeNameOf(R), '');
    Exit;
  end;

  if (Op = 'and') or (Op = 'or') then
  begin
    if (L.Kind = tnkBoolean) and (R.Kind = tnkBoolean) then
      Result := TyBoolean
    else
      ErrAtHint(N, 'the operand of ''' + Op + ''' must be Boolean, got ' +
        TypeNameOf(L) + ' and ' + TypeNameOf(R), '');
    Exit;
  end;

  ErrAtHint(N, 'internal error: unknown operator ''' + Op + '''', '');
end;

function CheckChain(N: TNode): PType;
{ A chain like 0 < X <= 100: the parser already checked that all
  operators point the same way. }
var
  I: Integer;
  T: PType;
  AllNum, AllStr: Boolean;
begin
  Result := nil;
  T := CheckExpr(N.Kids[0], nil);
  if T = nil then
    Exit;
  AllNum := IsNumeric(T);
  AllStr := T.Kind = tnkString;
  if not (AllNum or AllStr) then
  begin
    ErrAtHint(N, 'a chain of comparisons works for numbers and strings, got ' +
      TypeNameOf(T), '');
    Exit;
  end;
  for I := 1 to High(N.Kids) do
  begin
    T := CheckExpr(N.Kids[I], nil);
    if T = nil then
      Exit;
    if AllNum then
    begin
      if not IsNumeric(T) then
      begin
        ErrAtHint(N, 'a chain of comparisons must not mix numbers and ' +
          TypeNameOf(T), '');
        Exit;
      end;
    end
    else if T.Kind <> tnkString then
    begin
      ErrAtHint(N, 'a chain of comparisons must not mix strings and ' +
        TypeNameOf(T), '');
      Exit;
    end;
  end;
  Result := TyBoolean;
end;

function CheckIfExpr(N: TNode): PType;
var
  C, T, E: PType;
begin
  Result := nil;
  C := CheckExpr(N.Kids[0], TyBoolean);
  if C = nil then
    Exit;
  if C.Kind <> tnkBoolean then
  begin
    ErrAtHint(N, 'the condition of if must be Boolean, got ' +
      TypeNameOf(C), '');
    Exit;
  end;
  T := CheckExpr(N.Kids[1], nil);
  E := CheckExpr(N.Kids[2], nil);
  if (T = nil) or (E = nil) then
    Exit;
  if TypesEqual(T, E) then
    Result := T
  else if IsNumeric(T) and IsNumeric(E) then
    Result := TyReal
  else
    ErrAtHint(N, 'the branches of if have different types: ' +
      TypeNameOf(T) + ' and ' + TypeNameOf(E), '');
end;

function CheckArrayLit(N: TNode; Ctx: PType): PType;
var
  I: Integer;
  T, U: PType;
begin
  Result := nil;
  if Length(N.Kids) = 0 then
  begin
    if (Ctx <> nil) and (Ctx.Kind = tnkArray) then
      Exit(Ctx);
    ErrAtHint(N, 'cannot infer the type of an empty array',
      'give it a type, for example: V: array of Integer := [];');
    Exit;
  end;
  Result := CheckExpr(N.Kids[0], nil);
  if Result = nil then
    Exit;
  for I := 1 to High(N.Kids) do
  begin
    T := CheckExpr(N.Kids[I], nil);
    if T = nil then
      Exit;
    U := nil;
    if TypesEqual(Result, T) then
      U := Result
    else if IsNumeric(Result) and IsNumeric(T) then
      U := UnifyNum(Result, T);
    if U = nil then
    begin
      ErrAtHint(N.Kids[I], 'array elements have different types: ' +
        TypeNameOf(Result) + ' and ' + TypeNameOf(T), '');
      Exit;
    end;
    Result := U;
  end;
  Result := ArrayOf(Result);
end;

function CheckRecordInit(N: TNode): PType;
var
  Sym: TSym;
  I, J, Idx: Integer;
  FT, V: PType;
  Dup: Boolean;
begin
  Result := nil;
  if not (Lookup(N.Name, Sym) and (Sym.Kind = sType)) then
  begin
    ErrUnknown(N, '''' + N.Name + ''' is not a record type', AllTypeNames);
    Exit;
  end;
  if Sym.Ty.Kind <> tnkRecord then
  begin
    ErrAtHint(N, '''' + N.Name + ''' is not a record type', '');
    Exit;
  end;
  Result := Sym.Ty;
  for I := 0 to High(N.Names) do
  begin
    Dup := False;
    for J := 0 to I - 1 do
      if SameText(N.Names[J], N.Names[I]) then
        Dup := True;
    if Dup then
    begin
      ErrAtHint(N, 'field ''' + N.Names[I] + ''' is set twice', '');
      Continue;
    end;
    Idx := FieldIndex(Sym.Ty, N.Names[I]);
    if Idx < 0 then
    begin
      ErrNoField(N, Sym.Ty);
      Continue;
    end;
    FT := Sym.Ty.FieldTypes[Idx];
    V := CheckExpr(N.Kids[I], FT);
    if V = nil then
      Continue;
    if not AssignableTo(FT, V) then
      ErrAtHint(N.Kids[I], 'field ''' + N.Names[I] + ''': expected ' +
        TypeNameOf(FT) + ', got ' + TypeNameOf(V), '');
  end;
end;

function CheckIndex(N: TNode): PType;
var
  T, IdxTy: PType;
begin
  Result := nil;
  T := CheckExpr(N.Kids[0], nil);
  if T = nil then
    Exit;
  if T.Kind = tnkArray then
  begin
    IdxTy := CheckExpr(N.Kids[1], TyInteger);
    if IdxTy = nil then
      Exit;
    if not IsInteger(IdxTy) then
    begin
      ErrAtHint(N.Kids[1], 'index must be Integer, got ' +
        TypeNameOf(IdxTy), '');
      Exit;
    end;
    Result := T.Elem;
  end
  else if T.Kind = tnkString then
    ErrAtHint(N, 'strings cannot be indexed',
      'use Copy(S, Start, Count)')
  else
    ErrAtHint(N, TypeNameOf(T) + ' cannot be indexed',
      'only arrays can be indexed');
end;

function CheckFieldAcc(N: TNode): PType;
var
  T: PType;
  Idx: Integer;
begin
  Result := nil;
  T := CheckExpr(N.Kids[0], nil);
  if T = nil then
    Exit;
  if T.Kind <> tnkRecord then
  begin
    ErrAtHint(N, TypeNameOf(T) + ' is not a record and has no fields', '');
    Exit;
  end;
  Idx := FieldIndex(T, N.Name);
  if Idx < 0 then
  begin
    ErrNoField(N, T);
    Exit;
  end;
  Result := T.FieldTypes[Idx];
end;

function CheckExpr(N: TNode; Ctx: PType): PType;
var
  I: Integer;
begin
  case N.Kind of
    nkInt: Result := TyInteger;
    nkReal: Result := TyReal;
    nkBool: Result := TyBoolean;
    nkStr:
      begin
        { interpolated parts are expressions; errors inside them are
          reported by the recursive call }
        for I := 0 to High(N.Kids) do
          CheckExpr(N.Kids[I], nil);
        Result := TyString;
      end;
    nkIdent: Result := CheckIdent(N);
    nkArrayLit: Result := CheckArrayLit(N, Ctx);
    nkBin: Result := CheckBinOp(N);
    nkNot:
      begin
        Result := CheckExpr(N.Kids[0], TyBoolean);
        if (Result <> nil) and (Result.Kind <> tnkBoolean) then
        begin
          ErrAtHint(N, 'not works on Boolean, got ' + TypeNameOf(Result), '');
          Result := nil;
        end;
      end;
    nkNeg:
      begin
        Result := CheckExpr(N.Kids[0], nil);
        if (Result <> nil) and not IsNumeric(Result) then
        begin
          ErrAtHint(N, 'unary minus works on numbers, got ' +
            TypeNameOf(Result), '');
          Result := nil;
        end;
      end;
    nkChain: Result := CheckChain(N);
    nkIfExpr: Result := CheckIfExpr(N);
    nkCall: Result := CheckCallExpr(N, True);
    nkIndex: Result := CheckIndex(N);
    nkFieldAcc: Result := CheckFieldAcc(N);
    nkRecordInit: Result := CheckRecordInit(N);
  else
    begin
      ErrAtHint(N, 'internal error: unexpected node in an expression', '');
      Result := nil;
    end;
  end;
  N.Ty := Result;
end;
end.
