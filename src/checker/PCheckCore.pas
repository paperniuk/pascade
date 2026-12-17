{ shared checking state: the scope stack and its symbols,
  the current routine and loop depth, and the small helpers every
  other checker unit uses. }
unit PCheckCore;
{$mode delphi}{$H+}
interface
uses SysUtils, PSource, PErrors, PAst, PTypes, PBuiltins;

type
  TNodeList = array of TNode;

type
  TSymKind = (sVar, sConst, sParam, sRoutine, sComponent, sType,
    sLoopVar, sResult);

  TSym = record
    Name: string;        // lower case, for matching
    Disp: string;        // as written, for messages
    Kind: TSymKind;
    Ty: PType;
    Node: TNode;         // the declaration or routine node
    Owner: TNode;        // locals: the routine that owns them; nil: global
    ReadOnly: Boolean;
    Declared: Boolean;   // global data: its initial value was checked
    IsState: Boolean;    // declared in a state section
  end;

  TScope = record
    Syms: array of TSym;
  end;

var
  FScopes: array of TScope;   // FScopes[0] is the global scope
  FCurRoutine: TNode;         // routine being checked, nil in the main block
  FRetType: PType;            // return type of the routine being checked
  FInLoop: Integer;
  FInGlobalInit: Boolean;     // checking an initial value of global data
  FRecStack: array of string; // record types being resolved (recursion guard)
  FUserTypes: array of string; // names of the record types declared
  FHasView: Boolean;

var
  FCompNodes: array of TNode;  // the components, in declaration order
  FCompState: array of Integer; // for cycle detection: 0 none, 1 on the
                                // stack, 2 finished

procedure ScopePush;
procedure ScopePop;
procedure Declare(const Sym: TSym);
procedure CheckNotBuiltin(const Name: string; N: TNode);
procedure ErrAtHint(N: TNode; const Msg, Hint: string);
procedure ErrUnknown(N: TNode; const Msg: string;
  const Candidates: array of string);
function Lookup(const Name: string; out Sym: TSym): Boolean;
function VisibleNames: TStringArray;
function AllTypeNames: TStringArray;
function TypeNameOf(T: PType): string;
function AnA(const T: string): string;
function ListOf(const V: array of string): string;
function AllRoutineNames: TStringArray;
procedure DeclareSym(const Name: string; Kind: TSymKind; Ty: PType;
  Node, Owner: TNode; ReadOnly, IsState, Declared: Boolean);

function FindIn(const S: TScope; const Name: string): Integer;
implementation

{ CheckExpr is used by the helpers below; the dispatcher comes later. }



{ ------------------------------------------------------------------ }
{ small helpers                                                       }

function FindNameIn(const V: array of string; const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(V) do
    if SameText(V[I], Name) then
      Exit(I);
end;

function AnA(const T: string): string;
begin
  if (T <> '') and (UpCase(T[1]) in ['A', 'E', 'I', 'O', 'U']) then
    Result := 'an ' + T
  else
    Result := 'a ' + T;
end;

function TypeNameOf(T: PType): string;
begin
  if T = nil then
    Result := 'nothing'
  else
    Result := T.Name;
end;

function ListOf(const V: array of string): string;
{ "a, b, c" - for "valid properties" style hints. }
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(V) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + V[I];
  end;
end;

procedure ErrAt(N: TNode; const Msg: string);
begin
  Diagnose(Msg, '', N.Offset, N.Len);
end;

procedure ErrAtHint(N: TNode; const Msg, Hint: string);
begin
  Diagnose(Msg, Hint, N.Offset, N.Len);
end;

procedure ErrUnknown(N: TNode; const Msg: string;
  const Candidates: array of string);
var
  H: string;
begin
  H := DidYouMean(N.Name, Candidates);
  if H <> '' then
    H := 'did you mean ''' + H + '''?';
  Diagnose(Msg, H, N.Offset, N.Len);
end;

{ ------------------------------------------------------------------ }
{ scopes and symbols                                                  }

procedure ScopePush;
begin
  SetLength(FScopes, Length(FScopes) + 1);
  SetLength(FScopes[High(FScopes)].Syms, 0);
end;

procedure ScopePop;
begin
  if Length(FScopes) > 1 then
    SetLength(FScopes, Length(FScopes) - 1);
end;

function FindIn(const S: TScope; const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(S.Syms) do
    if S.Syms[I].Name = Name then
      Exit(I);
end;

function Lookup(const Name: string; out Sym: TSym): Boolean;
{ Searches the block scopes from the innermost out, then the global
  scope. }
var
  L, I: Integer;
begin
  Sym.Name := '';
  Sym.Disp := '';
  Sym.Kind := sVar;
  Sym.Ty := nil;
  Sym.Node := nil;
  Sym.Owner := nil;
  Sym.ReadOnly := False;
  Sym.Declared := False;
  Sym.IsState := False;
  Result := False;
  for L := High(FScopes) downto 0 do
  begin
    I := FindIn(FScopes[L], LowerCase(Name));
    if I >= 0 then
    begin
      Sym := FScopes[L].Syms[I];
      Exit(True);
    end;
  end;
end;

procedure Declare(const Sym: TSym);
{ Adds a symbol to the innermost scope, or reports a redeclaration. }
var
  L: Integer;
begin
  L := High(FScopes);
  if FindIn(FScopes[L], Sym.Name) >= 0 then
  begin
    ErrAtHint(Sym.Node, '''' + Sym.Disp + ''' is already declared in this block',
      'a nested block may declare its own ' + Sym.Disp);
    Exit;
  end;
  SetLength(FScopes[L].Syms, Length(FScopes[L].Syms) + 1);
  FScopes[L].Syms[High(FScopes[L].Syms)] := Sym;
end;

procedure DeclareSym(const Name: string; Kind: TSymKind; Ty: PType;
  Node, Owner: TNode; ReadOnly, IsState, Declared: Boolean);
var
  Sym: TSym;
begin
  Sym.Name := LowerCase(Name);
  Sym.Disp := Name;
  Sym.Kind := Kind;
  Sym.Ty := Ty;
  Sym.Node := Node;
  Sym.Owner := Owner;
  Sym.ReadOnly := ReadOnly;
  Sym.IsState := IsState;
  Sym.Declared := Declared;
  Declare(Sym);
end;


procedure CheckNotBuiltin(const Name: string; N: TNode);
begin
  if FindNameIn(ProtectedNames, Name) >= 0 then
    ErrAtHint(N, 'cannot redefine the built-in ''' + Name + '''',
      'built-in functions, constants, types and widgets keep their names');
end;

procedure MarkDeclared(const Name: string);
{ Flags a global symbol as initialized; used while checking the
  initial values in declaration order. }
var
  L, I: Integer;
begin
  for L := 0 to High(FScopes) do
  begin
    I := FindIn(FScopes[L], LowerCase(Name));
    if I >= 0 then
    begin
      FScopes[L].Syms[I].Declared := True;
      Exit;
    end;
  end;
end;

function VisibleNames: TStringArray;
{ Every name the code at this point can see - for "did you mean". }
var
  L, I, N: Integer;
begin
  N := 0;
  for L := 0 to High(FScopes) do
    Inc(N, Length(FScopes[L].Syms));
  SetLength(Result, N);
  N := 0;
  for L := 0 to High(FScopes) do
    for I := 0 to High(FScopes[L].Syms) do
    begin
      Result[N] := FScopes[L].Syms[I].Disp;
      Inc(N);
    end;
end;

function AllTypeNames: TStringArray;
const
  BuiltIn: array[0..6] of string = ('Integer', 'Real', 'Boolean',
    'String', 'TColor', 'TAlign', 'TButtonKind');
var
  I: Integer;
begin
  SetLength(Result, Length(BuiltIn) + Length(FUserTypes));
  for I := 0 to High(BuiltIn) do
    Result[I] := BuiltIn[I];
  for I := 0 to High(FUserTypes) do
    Result[Length(BuiltIn) + I] := FUserTypes[I];
end;

function AllWidgetNames: TStringArray;
begin
  Result := WidgetNames;
end;

function AllRoutineNames: TStringArray;
{ Candidates for "did you mean" on a call: visible names plus the
  built-in routines. }
var
  VN, BN: TStringArray;
  I: Integer;
begin
  VN := VisibleNames;
  BN := BuiltinFuncNames;
  SetLength(Result, Length(VN) + Length(BN));
  for I := 0 to High(VN) do
    Result[I] := VN[I];
  for I := 0 to High(BN) do
    Result[Length(VN) + I] := BN[I];
end;
end.
