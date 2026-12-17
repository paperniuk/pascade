{ PChecker - names, types and the rules of the language.

  Runs after the parser, before code generation. Reports up to 20
  diagnostics and does not report errors that merely follow from an
  earlier one: when a subexpression fails, its type is nil and the
  parent skips further checks on it.

  What is checked:

    - scopes: a name may be redeclared in a nested block, not in the
      same one; built-in names may not be redefined
    - types: the only implicit conversion is Integer -> Real
    - program kinds: a console program has no state/component/view,
      a program with a view has no global var
    - global initial values: computed in declaration order, they may
      not use data declared later and may not call user routines
    - function purity: a function computes, it does not act - no
      changing state or globals, no print, no calling procedures;
      Append/Remove/Clear are allowed on the function's own locals
    - the view: widget arguments, properties, events, Input bindings,
      component calls and component recursion

  The checker also rewrites two nodes so the code generator stays
  simple: a bare identifier that names a parameterless routine becomes
  a call, and a call of a record type with no arguments becomes a
  record construction with default fields. }

unit PChecker;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PBuiltins, PErrors;

procedure CheckProgram(Root: TNode);

implementation
uses PCheckTypes, PCheckExpr, PCheckStmt, PCheckDecls, PCheckView, PCheckComps;
{ ------------------------------------------------------------------ }
{ the driver                                                          }

procedure CheckProgram(Root: TNode);
var
  I, J: Integer;
  K: TNode;
  IsState: Boolean;
  T, V: PType;
  Last: TNode;
begin
  InitBuiltins;
  ErrorCount := 0;
  SetLength(FScopes, 1);
  SetLength(FScopes[0].Syms, 0);
  FCurRoutine := nil;
  FRetType := nil;
  FInLoop := 0;
  FInGlobalInit := False;
  SetLength(FRecStack, 0);
  SetLength(FUserTypes, 0);
  SetLength(FCompNodes, 0);
  SetLength(FCompState, 0);
  FHasView := False;

  for I := 0 to High(Root.Kids) do
    case Root.Kids[I].Kind of
      nkView, nkComponent:
        FHasView := True;
    else
      ;
    end;

  { pass 1: record types, in declaration order }
  for I := 0 to High(Root.Kids) do
    if Root.Kids[I].Kind = nkTypeDecl then
    begin
      NoteTypeName(Root.Kids[I], Root);
      RegisterType(Root.Kids[I]);
    end;

  { pass 2: every other global name }
  for I := 0 to High(Root.Kids) do
  begin
    K := Root.Kids[I];
    case K.Kind of
      nkConstDecl:
        begin
          CheckNotBuiltin(K.Name, K);
          DeclareSym(K.Name, sConst, nil, K, nil, True, False, False);
        end;
      nkDecl:
        begin
          IsState := (High(K.Strs) >= 0) and (K.Strs[0] = 'state');
          if IsState and not FHasView then
            ErrAtHint(K, 'state is not allowed in a console program',
              'a console program ends with begin...end and uses var');
          if (not IsState) and FHasView then
            ErrAtHint(K, 'var is not allowed in a program with a view',
              'use "state" in programs with a view');
          for J := 0 to High(K.Names) do
          begin
            CheckNotBuiltin(K.Names[J], K);
            DeclareSym(K.Names[J], sVar, nil, K, nil, False, IsState, False);
          end;
        end;
      nkRoutine:
        begin
          CheckNotBuiltin(K.Name, K);
          DeclareSym(K.Name, sRoutine, nil, K, nil, False, False, True);
        end;
      nkComponent:
        begin
          CheckNotBuiltin(K.Name, K);
          DeclareSym(K.Name, sComponent, nil, K, nil, False, False, True);
          SetLength(FCompNodes, Length(FCompNodes) + 1);
          FCompNodes[High(FCompNodes)] := K;
          SetLength(FCompState, Length(FCompState) + 1);
          FCompState[High(FCompState)] := 0;
        end;
    else
      ;
    end;
  end;

  { pass 3: routine and component signatures (parameter and result
    types are resolved once, here, and cached in their nodes) }
  for I := 0 to High(Root.Kids) do
    if Root.Kids[I].Kind in [nkRoutine, nkComponent] then
    begin
      K := Root.Kids[I];
      for J := 0 to High(K.Kids) do
        if K.Kids[J].Kind = nkParam then
          ResolveType(K.Kids[J].Kids[0]);
      if (K.Kind = nkRoutine) and K.IsFunction then
        ResolveType(K.RetTypeRef);
    end;

  { pass 4: recursive components }
  CheckComponentCycles;

  { pass 5: global initial values, in declaration order }
  FInGlobalInit := True;
  for I := 0 to High(Root.Kids) do
  begin
    K := Root.Kids[I];
    if K.Kind = nkConstDecl then
    begin
      T := CheckExpr(K.Kids[0], nil);
      K.Ty := T;
      UpdateGlobal(K.Name, T);
    end
    else if K.Kind = nkDecl then
    begin
      T := ResolveType(K.Kids[0]);
      if K.Kids[1] <> nil then
      begin
        V := CheckExpr(K.Kids[1], T);
        if V <> nil then
          if T = nil then
            T := V
          else if not AssignableTo(T, V) then
            ErrAtHint(K.Kids[1], 'type mismatch: expected ' +
              TypeNameOf(T) + ', got ' + TypeNameOf(V), '');
      end;
      if (K.Kids[0] = nil) and (K.Kids[1] = nil) then
        ErrAtHint(K, 'a declaration needs a type or a value',
          'for example: V := 10; or V: Integer;');
      K.Ty := T;
      for J := 0 to High(K.Names) do
        UpdateGlobal(K.Names[J], T);
    end;
  end;
  FInGlobalInit := False;

  { pass 6: routine bodies }
  for I := 0 to High(Root.Kids) do
    if Root.Kids[I].Kind = nkRoutine then
      CheckRoutine(Root.Kids[I]);

  { pass 7: components }
  for I := 0 to High(Root.Kids) do
    if Root.Kids[I].Kind = nkComponent then
      CheckComponent(Root.Kids[I]);

  { pass 8: the main block or the main view }
  Last := Root.Kids[High(Root.Kids)];
  if Last.Kind = nkBlock then
  begin
    if FHasView then
      ErrAtHint(Last, 'a program with a view or component must end with ' +
        'the view', '');
    CheckStmt(Last);
  end
  else if Last.Kind = nkView then
    CheckView(Last)
  else
    ErrAtHint(Last, 'internal error: the program has no main block', '');
end;
end.
