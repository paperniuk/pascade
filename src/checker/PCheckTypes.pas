{ types: resolving a type reference to a type, comparing
  types, and the path type of an lvalue. }
unit PCheckTypes;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, PTypes, PBuiltins, SysUtils, PErrors;

function ResolveType(Ref: TNode): PType;
function PathType(N, Root: TNode; BaseTy: PType): PType;
function AssignableTo(Target, Value: PType): Boolean;
function UnifyNum(A, B: PType): PType;
procedure ErrNoField(N: TNode; RecTy: PType);

function IsRelOp(const Op: string): Boolean;
implementation
uses PCheckExpr;
{ ------------------------------------------------------------------ }
{ types: resolving and comparing                                      }

function ResolveType(Ref: TNode): PType;
{ Resolves a type reference node and caches the result in it, so the
  same reference can be resolved repeatedly without duplicate errors.
  Returns nil when an error was already reported. }
var
  I: Integer;
  Sym: TSym;
begin
  Result := nil;
  if Ref = nil then
    Exit;
  if Ref.ResTy <> nil then
    Exit(Ref.ResTy);
  if SameText(Ref.Name, 'array') then
  begin
    Result := ResolveType(Ref.Kids[0]);
    if Result <> nil then
    begin
      Result := ArrayOf(Result);
      Ref.ResTy := Result;
    end;
    Exit;
  end;
  Result := BuiltinType(Ref.Name);
  if Result <> nil then
  begin
    Ref.ResTy := Result;
    Exit;
  end;
  if Lookup(Ref.Name, Sym) and (Sym.Kind = sType) then
  begin
    for I := 0 to High(FRecStack) do
      if FRecStack[I] = LowerCase(Ref.Name) then
      begin
        ErrAtHint(Ref, 'record ''' + Ref.Name + ''' cannot contain itself',
          'a record field must use a type that is already complete');
        Exit;
      end;
    Ref.ResTy := Sym.Ty;
    Exit(Sym.Ty);
  end;
  ErrUnknown(Ref, 'unknown type ''' + Ref.Name + '''', AllTypeNames);
end;

function UnifyNum(A, B: PType): PType;
{ Integer and Real unify to Real; equal types unify; else nil. }
begin
  if (A = B) and IsNumeric(A) then
    Exit(A);
  if IsNumeric(A) and IsNumeric(B) then
    Exit(TyReal);
  Result := nil;
end;

function AssignableTo(Target, Value: PType): Boolean;
{ The only implicit conversion is Integer to Real. }
begin
  Result := (Target <> nil) and (Value <> nil) and
    (TypesEqual(Target, Value) or
     ((Target.Kind = tnkReal) and (Value.Kind = tnkInteger)));
end;

function IsRelOp(const Op: string): Boolean;
begin
  Result := (Op = '<') or (Op = '<=') or (Op = '>') or (Op = '>=');
end;

function FieldNamesOf(T: PType): TStringArray;
var
  I: Integer;
begin
  SetLength(Result, Length(T.FieldNames));
  for I := 0 to High(T.FieldNames) do
    Result[I] := T.FieldNames[I];
end;

procedure ErrNoField(N: TNode; RecTy: PType);
var
  FN: array of string;
  H, Hint: string;
begin
  FN := FieldNamesOf(RecTy);
  H := DidYouMean(N.Name, FN);
  if H <> '' then
    Hint := 'valid fields: ' + ListOf(FN) + '; did you mean ''' + H + ''''
  else if Length(FN) > 0 then
    Hint := 'valid fields: ' + ListOf(FN)
  else
    Hint := '';
  if Length(FN) > 0 then
    ErrAtHint(N, 'record ''' + RecTy.Name + ''' has no field ''' +
      N.Name + '''', Hint)
  else
    ErrAtHint(N, 'record ''' + RecTy.Name + ''' has no fields', Hint);
end;

function PathType(N, Root: TNode; BaseTy: PType): PType;
{ The type at the end of a path like A[B].C: Root is the identifier
  node, N the outermost step. Errors are reported, nil means "already
  reported". }
var
  Steps: array of TNode;
  I, Idx: Integer;
  S, T: TNode;
  IdxTy: PType;
begin
  Result := BaseTy;
  S := N;
  while S <> Root do
  begin
    SetLength(Steps, Length(Steps) + 1);
    Steps[High(Steps)] := S;
    S := S.Kids[0];
  end;
  for I := High(Steps) downto 0 do
  begin
    T := Steps[I];
    if Result = nil then
      Exit;
    if T.Kind = nkIndex then
    begin
      if Result.Kind <> tnkArray then
      begin
        ErrAtHint(T, 'cannot index ' + AnA(TypeNameOf(Result)),
          'only arrays can be indexed');
        Result := nil;
        Exit;
      end;
      IdxTy := CheckExpr(T.Kids[1], TyInteger);
      if IdxTy = nil then
      begin
        Result := nil;
        Exit;
      end;
      if not IsInteger(IdxTy) then
      begin
        ErrAtHint(T, 'index must be Integer, got ' + TypeNameOf(IdxTy), '');
        Result := nil;
        Exit;
      end;
      Result := Result.Elem;
    end
    else
    begin
      if Result.Kind <> tnkRecord then
      begin
        ErrAtHint(T, TypeNameOf(Result) + ' is not a record and has no fields',
          '');
        Result := nil;
        Exit;
      end;
      Idx := FieldIndex(Result, T.Name);
      if Idx < 0 then
      begin
        ErrNoField(T, Result);
        Result := nil;
        Exit;
      end;
      Result := Result.FieldTypes[Idx];
    end;
  end;
end;
end.
