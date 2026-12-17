{ calls: checking a call against a routine or a built-in,
  argument by argument. }
unit PCheckCalls;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PBuiltins, SysUtils, PCheckTypes;

function CheckCallExpr(N: TNode; AsValue: Boolean): PType;
function CheckCallArgs(N: TNode; R: TNode): Boolean;

function CountParams(R: TNode): Integer;
implementation
uses PCheckExpr;
{ ------------------------------------------------------------------ }
{ calls                                                               }

type
  PTypeList = array of PType;

function CountParams(R: TNode): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(R.Kids) do
    if R.Kids[I].Kind = nkParam then
      Inc(Result, Length(R.Kids[I].Names));
end;

procedure CollectParamTypes(R: TNode; out Types: PTypeList);
var
  I, J, N: Integer;
  P: TNode;
begin
  SetLength(Types, CountParams(R));
  N := 0;
  for I := 0 to High(R.Kids) do
    if R.Kids[I].Kind = nkParam then
    begin
      P := R.Kids[I];
      for J := 0 to High(P.Names) do
      begin
        if N < Length(Types) then
          Types[N] := P.Kids[0].ResTy;
        Inc(N);
      end;
    end;
end;

function CheckCallArgs(N: TNode; R: TNode): Boolean;
{ Checks a call's arguments against the routine node R. False when an
  error was reported. }
var
  PTs: PTypeList;
  I: Integer;
  At: PType;
begin
  Result := True;
  CollectParamTypes(R, PTs);
  if Length(N.Kids) <> Length(PTs) then
  begin
    ErrAtHint(N, 'routine ''' + R.Name + ''' expects ' +
      IntToStr(Length(PTs)) + ' argument(s), got ' +
      IntToStr(Length(N.Kids)), '');
    Exit(False);
  end;
  for I := 0 to High(N.Kids) do
  begin
    At := CheckExpr(N.Kids[I], PTs[I]);
    if At = nil then
      Continue; // already reported
    if not AssignableTo(PTs[I], At) then
    begin
      ErrAtHint(N.Kids[I], 'argument ' + IntToStr(I + 1) +
        ': expected ' + TypeNameOf(PTs[I]) + ', got ' + TypeNameOf(At), '');
      Result := False;
    end;
  end;
end;

function ExpectedDesc(K: TBuiltinParamKind): string;
begin
  case K of
    bkNumeric: Result := 'a number';
    bkInteger: Result := 'Integer';
    bkReal: Result := 'Real';
    bkString: Result := 'String';
    bkBoolean: Result := 'Boolean';
    bkArray: Result := 'an array';
    bkStringOrArray: Result := 'String or array';
    bkElemOfFirst: Result := 'the element type of the first argument';
  end;
end;

function CheckBuiltinArg(K: TBuiltinParamKind; At: PType;
  ElemTy: PType): Boolean;
{ Does the checked argument type fit the parameter kind? }
begin
  case K of
    bkNumeric: Result := IsNumeric(At);
    bkInteger: Result := IsInteger(At);
    bkReal: Result := AssignableTo(TyReal, At);
    bkString: Result := At.Kind = tnkString;
    bkBoolean: Result := At.Kind = tnkBoolean;
    bkArray: Result := At.Kind = tnkArray;
    bkStringOrArray: Result := (At.Kind = tnkString) or (At.Kind = tnkArray);
    bkElemOfFirst: Result := (ElemTy <> nil) and AssignableTo(ElemTy, At);
  else
    Result := False;
  end;
end;

function CheckCallExpr(N: TNode; AsValue: Boolean): PType;
{ Checks a call node (user routine, built-in, or a record type used
  with empty parentheses). AsValue: the call is used where a value is
  expected, so a procedure is an error. }
var
  Sym: TSym;
  BF: TBuiltinFunc;
  I: Integer;
  AtTypes: array of PType;
  At, T, ElemTy: PType;
  R, Root: TNode;
begin
  Result := nil;

  { TTodo() with no arguments builds a record with default fields.
    The node is rewritten so the code generator has one thing to do. }
  if Lookup(N.Name, Sym) and (Sym.Kind = sType) and (Sym.Ty <> nil) and
    (Sym.Ty.Kind = tnkRecord) then
  begin
    if Length(N.Kids) <> 0 then
      ErrAtHint(N, '''' + N.Name + ''' is a record type, not a routine',
        'record fields are set like T(FieldName: value)');
    N.Kind := nkRecordInit;
    N.Ty := Sym.Ty;
    Exit(Sym.Ty);
  end;

  { a user routine or a component }
  if Lookup(N.Name, Sym) and (Sym.Kind in [sRoutine, sComponent]) then
  begin
    if Sym.Kind = sComponent then
    begin
      ErrAtHint(N, 'component ''' + N.Name + ''' cannot be called here',
        'components are used in a view, like ' + N.Name + '(...);');
      Exit;
    end;
    R := Sym.Node;
    if FInGlobalInit then
    begin
      ErrAtHint(N, 'initial values cannot call routines',
        'only built-in functions are allowed in initial values');
      Exit;
    end;
    if (FCurRoutine <> nil) and FCurRoutine.IsFunction and
      not R.IsFunction then
    begin
      ErrAtHint(N, 'a function cannot call the procedure ''' + R.Name + '''',
        'functions compute, procedures act');
      Exit;
    end;
    if CheckCallArgs(N, R) then
    begin
      if R.IsFunction then
        Result := R.RetTypeRef.ResTy
      else if AsValue then
      begin
        ErrAtHint(N, 'procedure ''' + R.Name +
          ''' cannot be used as a value',
          'procedures act; only functions return values');
        Result := nil;
        Exit;
      end;
    end;
    Exit;
  end;

  { a built-in routine }
  BF := FindBuiltinFunc(N.Name);
  if BF.Name = '' then
  begin
    ErrUnknown(N, 'unknown routine ''' + N.Name + '''', AllRoutineNames);
    Exit;
  end;
  if Length(N.Kids) <> Length(BF.Params) then
  begin
    ErrAtHint(N, '''' + BF.Name + ''' expects ' +
      IntToStr(Length(BF.Params)) + ' argument(s), got ' +
      IntToStr(Length(N.Kids)), '');
    Exit;
  end;

  SetLength(AtTypes, Length(N.Kids));
  for I := 0 to High(N.Kids) do
  begin
    At := CheckExpr(N.Kids[I], nil);
    AtTypes[I] := At;
    if At = nil then
      Continue;
    ElemTy := nil;
    if (I > 0) and (AtTypes[0] <> nil) and (AtTypes[0].Kind = tnkArray) then
      ElemTy := AtTypes[0].Elem;
    if not CheckBuiltinArg(BF.Params[I], At, ElemTy) then
    begin
      ErrAtHint(N.Kids[I], 'argument ' + IntToStr(I + 1) + ' of ''' +
        BF.Name + ''': expected ' + ExpectedDesc(BF.Params[I]) +
        ', got ' + TypeNameOf(At), '');
      Exit;
    end;
  end;

  { purity: the mutating built-ins inside a function need a local target
    - a local variable, or Result with its fields and elements, which
      belongs to the function }
  if BF.IsProcedure and (FCurRoutine <> nil) and FCurRoutine.IsFunction then
  begin
    Root := nil;
    if Length(N.Kids) > 0 then
    begin
      Root := N.Kids[0];
      while (Root.Kind = nkFieldAcc) or (Root.Kind = nkIndex) do
        Root := Root.Kids[0];
    end;
    if (Root = nil) or (Root.Kind <> nkIdent) then
      Root := nil;
    if Root <> nil then
      if Lookup(Root.Name, Sym) and (Sym.Kind in [sVar, sResult]) and
        (Sym.Owner = FCurRoutine) then
        Root := nil   { allowed }
      else
        Root := N.Kids[0];
    if Root <> nil then
    begin
      ErrAtHint(N, 'inside a function, ' + BF.Name + ' is only allowed on ' +
        'a local variable of this function or on Result',
        'functions compute, procedures act');
      Exit;
    end;
  end;

  case BF.ResultKind of
    brVoid:
      if AsValue then
      begin
        ErrAtHint(N, 'procedure ''' + BF.Name +
          ''' cannot be used as a value', '');
        Exit;
      end;
    brInteger: Result := TyInteger;
    brReal: Result := TyReal;
    brString: Result := TyString;
    brBoolean: Result := TyBoolean;
    brSameAsFirst:
      if SameText(BF.Name, 'Abs') then
        Result := AtTypes[0]
      else
        Result := UnifyNum(AtTypes[0], AtTypes[1]);
  else
    ;
  end;
end;
end.
