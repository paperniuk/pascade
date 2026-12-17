{ lvalues and statements: what an assignment may touch,
  and one function per statement node. }
unit PCheckStmt;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PCheckTypes, PBuiltins, PErrors;

procedure CheckStmt(N: TNode);
procedure SetupLoopScope(N: TNode);
procedure EndLoopScope;

implementation
uses PCheckExpr, PCheckCalls;
{ ------------------------------------------------------------------ }
{ lvalues and statements                                              }

function CheckLValue(N: TNode): PType;
{ The type of an assignment target, or nil when it is not one. }
var
  Sym: TSym;
  Root: TNode;
begin
  Result := nil;
  Root := N;
  while (Root.Kind = nkFieldAcc) or (Root.Kind = nkIndex) do
    Root := Root.Kids[0];
  if Root.Kind <> nkIdent then
  begin
    ErrAtHint(N, 'this is not a variable', '');
    Exit;
  end;
  if not Lookup(Root.Name, Sym) then
  begin
    ErrUnknown(Root, 'unknown variable ''' + Root.Name + '''', VisibleNames);
    Exit;
  end;
  case Sym.Kind of
    sVar, sResult: ;
    sConst:
      ErrAtHint(Root, 'constant ''' + Sym.Disp + ''' cannot be assigned', '');
    sParam:
      ErrAtHint(Root, 'parameter ''' + Sym.Disp + ''' is read-only', '');
    sLoopVar:
      ErrAtHint(Root, 'loop variable ''' + Sym.Disp +
        ''' cannot be assigned', '');
  else
    begin
      ErrAtHint(Root, '''' + Sym.Disp + ''' is not a variable', '');
      Exit;
    end;
  end;
  { function purity: only the function's own locals may change }
  if (FCurRoutine <> nil) and FCurRoutine.IsFunction and
    (Sym.Owner <> FCurRoutine) then
  begin
    if Sym.IsState then
      ErrAtHint(Root, 'a function cannot change state',
        'move the change into a procedure')
    else
      ErrAtHint(Root, 'a function cannot change global variables',
        'functions compute, procedures act');
    Exit;
  end;
  if Sym.Ty = nil then
    Exit; // the declaration already reported an error
  Result := PathType(N, Root, Sym.Ty);
end;

procedure CheckAssign(N: TNode);
var
  T, V: PType;
begin
  T := CheckLValue(N.Kids[0]);
  if T = nil then
    Exit;
  V := CheckExpr(N.Kids[1], T);
  if V = nil then
    Exit;
  if not AssignableTo(T, V) then
    ErrAtHint(N.Kids[1], 'type mismatch: expected ' + TypeNameOf(T) +
      ', got ' + TypeNameOf(V), '');
end;

procedure CheckForBound(ND: TNode; T: PType);
begin
  if (T <> nil) and not IsInteger(T) then
    ErrAtHint(ND, 'the bounds of a for loop must be Integer, got ' +
      TypeNameOf(T), '');
end;

procedure SetupLoopScope(N: TNode);
{ Checks a for head (bounds, step, or the array of for-in), pushes the
  loop scope and declares the loop variables. The caller checks the
  body and calls EndLoopScope. }
var
  Sym: TSym;
  T: PType;
begin
  if N.Kind = nkForTo then
  begin
    T := CheckExpr(N.Kids[0], TyInteger);
    CheckForBound(N.Kids[0], T);
    T := CheckExpr(N.Kids[1], TyInteger);
    CheckForBound(N.Kids[1], T);
    if (High(N.Strs) >= 1) and (N.Strs[1] = 'step') then
    begin
      T := CheckExpr(N.Kids[2], TyInteger);
      if (T <> nil) and not IsInteger(T) then
        ErrAtHint(N.Kids[2], 'the step of a for loop must be Integer, got ' +
          TypeNameOf(T), '');
    end;
    T := nil;
  end
  else
  begin
    T := CheckExpr(N.Kids[0], nil);
    if (T <> nil) and (T.Kind <> tnkArray) then
      ErrAtHint(N.Kids[0], '''for in'' needs an array, got ' +
        TypeNameOf(T), '');
  end;

  ScopePush;
  Sym.Name := LowerCase(N.Names[0]);
  Sym.Disp := N.Names[0];
  Sym.Kind := sLoopVar;
  Sym.Node := N;
  Sym.Owner := FCurRoutine;
  Sym.ReadOnly := True;
  Sym.Declared := True;
  Sym.IsState := False;
  if N.Kind = nkForIn then
  begin
    Sym.Ty := nil;
    if (T <> nil) and (T.Kind = tnkArray) then
      Sym.Ty := T.Elem;
  end
  else
    Sym.Ty := TyInteger;
  Declare(Sym);

  if (N.Kind = nkForIn) and (High(N.Names) >= 1) and (N.Names[1] <> '') then
  begin
    Sym.Name := LowerCase(N.Names[1]);
    Sym.Disp := N.Names[1];
    Sym.Ty := TyInteger;
    Declare(Sym);
  end;
  Inc(FInLoop);
end;

procedure EndLoopScope;
begin
  Dec(FInLoop);
  ScopePop;
end;

procedure CheckStmt(N: TNode);
var
  I: Integer;
  T, V: PType;
begin
  case N.Kind of
    nkBlock:
      begin
        ScopePush;
        for I := 0 to High(N.Kids) do
          CheckStmt(N.Kids[I]);
        ScopePop;
      end;

    nkAssign:
      CheckAssign(N);

    nkCall:
      CheckCallExpr(N, False);

    nkPrint:
      begin
        if (FCurRoutine <> nil) and FCurRoutine.IsFunction then
          ErrAtHint(N, 'print is not allowed inside a function',
            'functions compute, procedures act');
        for I := 0 to High(N.Kids) do
        begin
          T := CheckExpr(N.Kids[I], nil);
          if (T <> nil) and IsComposite(T) then
            ErrAtHint(N.Kids[I], 'cannot print an array or a record',
              'print a value, for example a field of a record');
        end;
      end;

    nkIf:
      begin
        T := CheckExpr(N.Kids[0], TyBoolean);
        if (T <> nil) and (T.Kind <> tnkBoolean) then
          ErrAtHint(N.Kids[0], 'the condition must be Boolean, got ' +
            TypeNameOf(T), '');
        CheckStmt(N.Kids[1]);
        if High(N.Kids) >= 2 then
          CheckStmt(N.Kids[2]);
      end;

    nkWhile:
      begin
        T := CheckExpr(N.Kids[0], TyBoolean);
        if (T <> nil) and (T.Kind <> tnkBoolean) then
          ErrAtHint(N.Kids[0], 'the condition must be Boolean, got ' +
            TypeNameOf(T), '');
        Inc(FInLoop);
        CheckStmt(N.Kids[1]);
        Dec(FInLoop);
      end;

    nkRepeat:
      begin
        Inc(FInLoop);
        CheckStmt(N.Kids[0]);
        Dec(FInLoop);
        T := CheckExpr(N.Kids[1], TyBoolean);
        if (T <> nil) and (T.Kind <> tnkBoolean) then
          ErrAtHint(N.Kids[1], 'the condition must be Boolean, got ' +
            TypeNameOf(T), '');
      end;

    nkForTo, nkForIn:
      begin
        SetupLoopScope(N);
        CheckStmt(N.Kids[High(N.Kids)]);
        EndLoopScope;
      end;

    nkBreak, nkContinue:
      if FInLoop = 0 then
      begin
        if N.Kind = nkBreak then
          ErrAtHint(N, '''break'' is only allowed inside a loop', '')
        else
          ErrAtHint(N, '''continue'' is only allowed inside a loop', '');
      end;

    nkExit:
      begin
        if High(N.Kids) >= 0 then
        begin
          if (FCurRoutine = nil) or not FCurRoutine.IsFunction then
            ErrAtHint(N, 'Exit with a value is only allowed inside a function',
              '');
          V := CheckExpr(N.Kids[0], FRetType);
          if (V <> nil) and (FCurRoutine <> nil) and FCurRoutine.IsFunction then
            if not AssignableTo(FRetType, V) then
              ErrAtHint(N.Kids[0], 'type mismatch: expected ' +
                TypeNameOf(FRetType) + ', got ' + TypeNameOf(V), '');
        end;
      end;

    nkInlineVar:
      begin
        if (N.Kids[0] = nil) and (N.Kids[1] = nil) then
        begin
          ErrAtHint(N, 'a declaration needs a type or a value',
            'for example: var N := 10; or var N: Integer;');
          Exit;
        end;
        T := ResolveType(N.Kids[0]);
        if N.Kids[1] <> nil then
        begin
          V := CheckExpr(N.Kids[1], T);
          if V <> nil then
          begin
            if T = nil then
              T := V
            else if not AssignableTo(T, V) then
              ErrAtHint(N.Kids[1], 'type mismatch: expected ' +
                TypeNameOf(T) + ', got ' + TypeNameOf(V), '');
          end;
        end;
        if T = nil then
          Exit; // already reported
        N.Ty := T;
        CheckNotBuiltin(N.Name, N);
        DeclareSym(N.Name, sVar, T, N, FCurRoutine, False, False, True);
      end;
  else
    ErrAtHint(N, 'internal error: unexpected statement', '');
  end;
  CheckErrorLimit;
end;
end.
