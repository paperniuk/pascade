{ symbol and type declaration helpers: registering types,
  locals and globals, and CheckRoutine. }
unit PCheckDecls;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PBuiltins;

function RegisterType(D: TNode): PType;
procedure NoteTypeName(D: TNode; Root: TNode);
procedure CheckRoutine(R: TNode);
procedure UpdateGlobal(const Name: string; T: PType);

implementation
uses SysUtils, PCheckExpr, PCheckTypes, PCheckStmt, PErrors;
{ ------------------------------------------------------------------ }
{ symbol and type declaration helpers                                 }



procedure UpdateGlobal(const Name: string; T: PType);
{ Fills in the type of a global after its initial value was checked,
  and marks it declared. }
var
  I: Integer;
begin
  I := FindIn(FScopes[0], LowerCase(Name));
  if I >= 0 then
  begin
    if T <> nil then
      FScopes[0].Syms[I].Ty := T;
    FScopes[0].Syms[I].Declared := True;
  end;
end;

procedure NoteTypeName(D: TNode; Root: TNode);
{ A soft style note: type names conventionally start with T followed
  by an upper-case letter. Never counts as an error. }
var
  I: Integer;
  Suggested, Hint: string;
  K: TNode;
  Clash: Boolean;
begin
  if (Length(D.Name) >= 2) and (D.Name[1] in ['T', 't']) and
     (D.Name[2] in ['A'..'Z']) then
    Exit;
  Suggested := 'T' + UpperCase(D.Name[1]) + Copy(D.Name, 2, MaxInt);
  Clash := False;
  for I := 0 to High(Root.Kids) do
  begin
    K := Root.Kids[I];
    if (K <> D) and (K.Kind = nkTypeDecl) and
       SameText(K.Name, Suggested) then
    begin
      Clash := True;
      Break;
    end;
  end;
  Hint := 'type names usually start with T';
  if not Clash then
    Hint := Hint + ': ' + Suggested;
  Note('type name ''' + D.Name + ''' does not start with T', Hint,
    D.Offset + D.Len - Length(D.Name), Length(D.Name));
end;

function RegisterType(D: TNode): PType;
{ Declares the record type first, so a reference to itself can be
  caught, then resolves the fields. }
var
  T: PType;
  F: TNode;
  FT: PType;
  Sym: TSym;
  I, J: Integer;
begin
  Result := nil;
  CheckNotBuiltin(D.Name, D);
  if Lookup(D.Name, Sym) then
  begin
    Diagnose('the name ''' + D.Name + ''' is already declared', '',
      D.Offset + D.Len - Length(D.Name), Length(D.Name));
    Exit;
  end;
  T := NewType(tnkRecord, D.Name);
  DeclareSym(D.Name, sType, T, D, nil, False, False, True);
  SetLength(FUserTypes, Length(FUserTypes) + 1);
  FUserTypes[High(FUserTypes)] := D.Name;

  SetLength(FRecStack, Length(FRecStack) + 1);
  FRecStack[High(FRecStack)] := LowerCase(D.Name);
  for I := 0 to High(D.Kids) do
  begin
    F := D.Kids[I]; // nkField
    FT := ResolveType(F.Kids[0]);
    for J := 0 to High(F.Names) do
    begin
      if FieldIndex(T, F.Names[J]) >= 0 then
        ErrAtHint(F, 'duplicate field ''' + F.Names[J] + ''' in record ''' +
          D.Name + '''', '');
      SetLength(T.FieldNames, Length(T.FieldNames) + 1);
      T.FieldNames[High(T.FieldNames)] := F.Names[J];
      SetLength(T.FieldTypes, Length(T.FieldTypes) + 1);
      T.FieldTypes[High(T.FieldTypes)] := FT;
    end;
  end;
  SetLength(FRecStack, Length(FRecStack) - 1);
  Result := T;
end;

procedure CheckLocalDecl(D: TNode; Owner: TNode);
{ Declares one nkDecl in the current scope; its initial value is
  checked here. Used for the locals of a routine. }
var
  I: Integer;
  T, V: PType;
begin
  T := ResolveType(D.Kids[0]);
  if D.Kids[1] <> nil then
  begin
    V := CheckExpr(D.Kids[1], T);
    if V <> nil then
      if T = nil then
        T := V
      else if not AssignableTo(T, V) then
        ErrAtHint(D.Kids[1], 'type mismatch: expected ' + TypeNameOf(T) +
          ', got ' + TypeNameOf(V), '');
  end;
  if (T = nil) and (D.Kids[0] = nil) and (D.Kids[1] = nil) then
    ErrAtHint(D, 'a declaration needs a type or a value',
      'for example: V := 10; or V: Integer;');
  D.Ty := T; // the code generator needs it for declarations without a value
  for I := 0 to High(D.Names) do
  begin
    CheckNotBuiltin(D.Names[I], D);
    DeclareSym(D.Names[I], sVar, T, D, Owner, False, False, True);
  end;
end;

procedure CheckRoutine(R: TNode);
var
  Saved: TNode;
  I, J: Integer;
  P: TNode;
begin
  Saved := FCurRoutine;
  FCurRoutine := R;
  ScopePush; // routine scope: parameters, Result, locals
  for I := 0 to High(R.Kids) do
    if R.Kids[I].Kind = nkParam then
    begin
      P := R.Kids[I];
      for J := 0 to High(P.Names) do
      begin
        CheckNotBuiltin(P.Names[J], P);
        DeclareSym(P.Names[J], sParam, P.Kids[0].ResTy, P, R, True, False,
          True);
      end;
    end;
  if R.IsFunction then
  begin
    FRetType := R.RetTypeRef.ResTy;
    if FRetType = nil then
      FRetType := TyInteger; // already reported
    DeclareSym('Result', sResult, FRetType, R, R, False, False, True);
  end;
  for I := 0 to High(R.Kids) do
    if R.Kids[I].Kind = nkLocalVars then
      for J := 0 to High(R.Kids[I].Kids) do
        CheckLocalDecl(R.Kids[I].Kids[J], R);
  for I := 0 to High(R.Kids) do
    if R.Kids[I].Kind = nkBlock then
      CheckStmt(R.Kids[I]);
  ScopePop;
  FCurRoutine := Saved;
end;
end.
