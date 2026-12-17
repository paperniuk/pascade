{ the view: widgets, properties, events, Input bindings,
  components and the view item loop. }
unit PCheckView;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PBuiltins, PErrors, SysUtils;

procedure CheckComponent(C: TNode);

procedure CheckView(V: TNode);
implementation
uses PCheckExpr, PCheckCalls, PCheckTypes, PCheckStmt;
{ ------------------------------------------------------------------ }
{ the view                                                           }

procedure CheckViewItem(N: TNode); forward;
procedure CheckViewBranch(B: TNode); forward;

function IsColorLiteral(const S: string): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  if (Length(S) <> 7) or (S[1] <> '#') then
    Exit;
  for I := 2 to 7 do
  begin
    C := S[I];
    if not (C in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit;
  end;
  Result := True;
end;

procedure CheckEventProp(const PName: string; V: TNode);
{ OnClick, OnChange and OnEnter take one of your own procedures:
  a bare name (no parameters) or a call. The procedure runs when the
  event happens; its arguments are evaluated when the view is built. }
var
  Sym: TSym;
begin
  if FindBuiltinFunc(V.Name).Name <> '' then
  begin
    ErrAtHint(V, 'the event ''' + PName + ''' must be one of your own procedures',
      'built-in routines cannot be event handlers');
    Exit;
  end;
  if not (Lookup(V.Name, Sym) and (Sym.Kind = sRoutine)) then
  begin
    if V.Kind in [nkCall, nkIdent] then
      ErrUnknown(V, 'unknown routine ''' + V.Name + '''', AllRoutineNames)
    else
      ErrAtHint(V, 'the event ''' + PName + ''' needs a procedure call',
        'for example: ' + PName + ' := Add; or ' + PName + ' := Do(X);');
    Exit;
  end;
  if V.Kind = nkCall then
  begin
    if Sym.Node.IsFunction then
      ErrAtHint(V, 'the event ''' + PName +
        ''' needs a procedure, not a function',
        'functions compute, procedures act')
    else
      CheckCallArgs(V, Sym.Node);
  end
  else if V.Kind = nkIdent then
  begin
    if Sym.Node.IsFunction then
      ErrAtHint(V, 'the event ''' + PName +
        ''' needs a procedure, not a function',
        'functions compute, procedures act')
    else if CountParams(Sym.Node) <> 0 then
      ErrAtHint(V, 'the event ''' + PName +
        ''' needs a procedure without arguments',
        'give the arguments: ' + PName + ' := ' + V.Name + '(...);')
  end
  else
    ErrAtHint(V, 'the event ''' + PName + ''' needs a procedure call',
      'for example: ' + PName + ' := Add; or ' + PName + ' := Do(X);');
end;

procedure CheckProp(W: TWidgetInfo; P: TNode);
var
  PI: TPropInfo;
  EC: TEnumConstInfo;
  V: TNode;
  PT: PType;
  ExpectedTy: PType;
  Valid: TStringArray;
  H, Hint, S: string;
  I: Integer;
begin
  PI := FindProp(W.Name, P.Name);
  if PI.Name = '' then
  begin
    Valid := WidgetPropNames(W.Name);
    H := DidYouMean(P.Name, Valid);
    if H <> '' then
      Hint := 'valid properties: ' + ListOf(Valid) +
        '; did you mean ''' + H + ''''
    else
      Hint := 'valid properties: ' + ListOf(Valid);
    Diagnose('widget ''' + W.Name + ''' has no property ''' + P.Name + '''',
      Hint, P.Offset, P.Len);
    Exit;
  end;
  V := P.Kids[0];
  case PI.Kind of
    pkInt:
      begin
        PT := CheckExpr(V, TyInteger);
        if (PT <> nil) and not IsInteger(PT) then
          ErrAtHint(V, 'property ''' + P.Name + ''' must be Integer, got ' +
            TypeNameOf(PT), '');
      end;

    pkBool:
      begin
        PT := CheckExpr(V, TyBoolean);
        if (PT <> nil) and (PT.Kind <> tnkBoolean) then
          ErrAtHint(V, 'property ''' + P.Name + ''' must be Boolean, got ' +
            TypeNameOf(PT), '');
      end;

    pkString:
      begin
        PT := CheckExpr(V, TyString);
        if (PT <> nil) and (PT.Kind <> tnkString) then
          ErrAtHint(V, 'property ''' + P.Name + ''' must be String, got ' +
            TypeNameOf(PT), '');
      end;

    pkColor:
      begin
        PT := CheckExpr(V, nil);
        if PT = nil then
          Exit;
        if PT.Kind = tnkEnum then
        begin
          if PT <> TyColor then
            ErrAtHint(V, 'property ''' + P.Name +
              ''' expects a TColor value, got ' + TypeNameOf(PT), '');
        end
        else if (PT.Kind = tnkString) and (V.Kind = nkStr) and
          (High(V.Kids) < 0) then
        begin
          { a plain literal: check the #RRGGBB format at compile time }
          S := '';
          for I := 0 to High(V.Strs) do
            S := S + V.Strs[I];
          if not IsColorLiteral(S) then
            ErrAtHint(V, 'invalid color literal ''' + S +
              '''; expected #RRGGBB', '');
        end
        else
          ErrAtHint(V, 'property ''' + P.Name +
            ''' expects a color: a name like Red, or a literal #RRGGBB', '');
      end;

    pkAlign, pkButtonKind:
      begin
        if PI.Kind = pkAlign then
          ExpectedTy := TyAlign
        else
          ExpectedTy := TyButtonKind;
        PT := CheckExpr(V, nil);
        if PT = nil then
          Exit;
        if PT <> ExpectedTy then
        begin
          ErrAtHint(V, 'property ''' + P.Name + ''' expects a ' +
            ExpectedTy.Name + ' value, got ' + TypeNameOf(PT), '');
          Exit;
        end;
        if V.Kind = nkIdent then
        begin
          EC := FindEnumConst(V.Name);
          if (EC.Name <> '') and (EC.OnlyForProp <> '') and
            not SameText(EC.OnlyForProp, P.Name) then
            ErrAtHint(V, 'the value ''' + V.Name + ''' is only allowed in ' +
              'property ''' + EC.OnlyForProp + '''', '');
        end;
      end;

    pkEvent:
      CheckEventProp(P.Name, V);
  else
    ErrAtHint(P, 'internal error: unknown property kind', '');
  end;
end;

procedure CheckInputBinding(Arg: TNode);
{ Input binds two ways to an assignable place in state: when the user
  types, the variable changes; when the program changes it, the field
  changes. Only a state variable may be bound. }
var
  Sym: TSym;
  Root: TNode;
  T: PType;
begin
  Root := Arg;
  while (Root.Kind = nkFieldAcc) or (Root.Kind = nkIndex) do
    Root := Root.Kids[0];
  if Root.Kind <> nkIdent then
  begin
    ErrAtHint(Arg, 'Input binds to a state variable',
      'for example: Input Draft');
    Exit;
  end;
  if not Lookup(Root.Name, Sym) then
  begin
    ErrUnknown(Root, 'unknown variable ''' + Root.Name + '''', VisibleNames);
    Exit;
  end;
  if (Sym.Kind <> sVar) or not Sym.IsState then
  begin
    ErrAtHint(Root, 'Input binds only to a state variable',
      'declare the variable in the state section');
    Exit;
  end;
  T := PathType(Arg, Root, Sym.Ty);
  if T = nil then
    Exit;
  if T.Kind <> tnkString then
    ErrAtHint(Arg, 'Input must bind to a String, got ' + TypeNameOf(T), '');
end;

procedure CheckWidget(N: TNode);
var
  W: TWidgetInfo;
  I, First: Integer;
  K: TNode;
  PT: PType;
  ReportedLeaf: Boolean;
begin
  W := FindWidget(N.Name);
  First := 0;
  if (High(N.Strs) >= 0) and (N.Strs[0] = 'arg') then
  begin
    case W.Arg of
      wakString:
        begin
          PT := CheckExpr(N.Kids[0], TyString);
          if (PT <> nil) and (PT.Kind <> tnkString) then
            ErrAtHint(N.Kids[0], 'widget ''' + W.Name +
              ''' expects a String argument, got ' + TypeNameOf(PT), '');
        end;
      wakStateString:
        CheckInputBinding(N.Kids[0]);
    else
      ;
    end;
    First := 1;
  end;
  ReportedLeaf := False;
  for I := First to High(N.Kids) do
  begin
    K := N.Kids[I];
    if K.Kind = nkProp then
      CheckProp(W, K)
    else if not W.HasChildren then
    begin
      if not ReportedLeaf then
      begin
        ErrAtHint(K, 'widget ''' + W.Name + ''' cannot have children', '');
        ReportedLeaf := True;
      end;
    end
    else
      CheckViewItem(K);
  end;
end;

procedure CheckViewItem(N: TNode);
var
  Sym: TSym;
  T: PType;
  I: Integer;
begin
  case N.Kind of
    nkWidget:
      CheckWidget(N);

    nkComp:
      if Lookup(N.Name, Sym) and (Sym.Kind = sComponent) then
        CheckCallArgs(N, Sym.Node)
      else
        ErrUnknown(N, 'unknown component ''' + N.Name + '''', VisibleNames);

    nkIf:
      begin
        T := CheckExpr(N.Kids[0], TyBoolean);
        if (T <> nil) and (T.Kind <> tnkBoolean) then
          ErrAtHint(N.Kids[0], 'the condition of if must be Boolean, got ' +
            TypeNameOf(T), '');
        CheckViewBranch(N.Kids[1]);
        if High(N.Kids) >= 2 then
          CheckViewBranch(N.Kids[2]);
      end;

    nkForTo, nkForIn:
      begin
        SetupLoopScope(N);
        CheckViewBranch(N.Kids[High(N.Kids)]);
        EndLoopScope;
      end;
  else
    ErrAtHint(N, 'internal error: unexpected node in the view', '');
  end;
  CheckErrorLimit;
end;

procedure CheckViewBranch(B: TNode);
var
  I: Integer;
begin
  if B.Kind = nkBlock then
  begin
    ScopePush;
    for I := 0 to High(B.Kids) do
      CheckViewItem(B.Kids[I]);
    ScopePop;
  end
  else
    CheckViewItem(B);
end;

procedure CheckView(V: TNode);
var
  I: Integer;
begin
  for I := 0 to High(V.Kids) do
    CheckViewItem(V.Kids[I]);
end;

procedure CheckComponent(C: TNode);
var
  I, J: Integer;
  Saved: TNode;
  P: TNode;
begin
  Saved := FCurRoutine;
  FCurRoutine := nil;
  ScopePush;
  for I := 0 to High(C.Kids) do
    if C.Kids[I].Kind = nkParam then
    begin
      P := C.Kids[I];
      for J := 0 to High(P.Names) do
      begin
        CheckNotBuiltin(P.Names[J], P);
        DeclareSym(P.Names[J], sParam, P.Kids[0].ResTy, P, C, True, False,
          True);
      end;
    end;
  for I := 0 to High(C.Kids) do
    if C.Kids[I].Kind = nkView then
    begin
      ScopePush;
      CheckView(C.Kids[I]);
      ScopePop;
    end;
  ScopePop;
  FCurRoutine := Saved;
end;
end.
