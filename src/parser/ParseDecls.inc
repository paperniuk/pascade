{ ParseDecls.inc - part of unit PParser (src/parser).
  Included by PParser.pas. Holds the program and section bodies only;
  no unit header and no uses of its own. }
{ program and sections                                                }

function TPParser.ParseProgram: TNode;
var
  T, NameTok: TToken;
  Root: TNode;
begin
  T := Expect(tkProgram, '''program''');
  NameTok := Expect(tkIdent, 'program name');
  Expect(tkSemi, ''';'' after the program name');
  Root := TNode.Create(nkProgram, T.Offset,
    NameTok.Offset + NameTok.Len - T.Offset);
  Root.Name := NameTok.Name;

  while not (CurTok.Kind in [tkBegin, tkView, tkEOF]) do
    case CurTok.Kind of
      tkType: ParseTypeSec(Root);
      tkConst: ParseConstSec(Root);
      tkVar: ParseVarSec(Root);
      tkState: ParseVarSec(Root);
      tkProcedure, tkFunction: ParseRoutine(Root);
      tkComponent: ParseComponent(Root);
    else
      Die('expected a section (type, const, var, state, procedure, ' +
        'function, component), begin or view but found ' +
        TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
    end;

  if Check(tkBegin) then
    Root.Kids += [ParseBlock]
  else if Check(tkView) then
    Root.Kids += [ParseView]
  else
    Die('expected ''begin'' or ''view'' but found ' + TokDesc(CurTok),
      '', CurTok.Offset, CurTok.Len);
  Expect(tkDot, '''. at the end of the program');
  if not Check(tkEOF) then
    Die('unexpected ' + TokDesc(CurTok) + ' after the end of the program',
      '', CurTok.Offset, CurTok.Len);
  Result := Root;
end;

function TPParser.ParseExprTop: TNode;
begin
  Result := ParseExpr;
  if not Check(tkEOF) then
    Die('unexpected ' + TokDesc(CurTok) +
      ' inside the expression of a string', '', CurTok.Offset, CurTok.Len);
end;

procedure TPParser.ParseTypeSec(Root: TNode);
var
  T, NameTok: TToken;
  Decl: TNode;
begin
  T := Expect(tkType, '''type''');
  while Check(tkIdent) do
  begin
    NameTok := Expect(tkIdent, 'record type name');
    Expect(tkEq, '''= after the type name');
    Decl := TNode.Create(nkTypeDecl, T.Offset,
      NameTok.Offset + NameTok.Len - T.Offset);
    Decl.Name := NameTok.Name;
    PushOpen('record ''' + NameTok.Name + '''', NameTok.Offset);
    Expect(tkRecord, '''record''');
    while Check(tkIdent) do
      Decl.Kids += [ParseFieldList];
    ExpectEnd;
    Expect(tkSemi, ''';'' after the record ''end''');
    Root.Kids += [Decl];
  end;
end;

function TPParser.ParseFieldList: TNode;
var
  T, NameTok: TToken;
  F: TNode;
begin
  T := CurTok;
  F := TNode.Create(nkField, T.Offset, T.Len);
  repeat
    NameTok := Expect(tkIdent, 'field name');
    F.Names += [NameTok.Name];
  until not Accept(tkComma);
  Expect(tkColon, ''':'' after the field name');
  F.Kids += [ParseTypeRef];
  Expect(tkSemi, ''';'' after the field');
  Result := F;
end;

procedure TPParser.ParseConstSec(Root: TNode);
var
  T, NameTok: TToken;
  N: TNode;
begin
  Expect(tkConst, '''const''');
  while Check(tkIdent) do
  begin
    NameTok := Expect(tkIdent, 'constant name');
    Expect(tkEq, '''= after the constant name');
    N := TNode.Create(nkConstDecl, NameTok.Offset, NameTok.Len);
    N.Name := NameTok.Name;
    N.Kids += [ParseExpr];
    Expect(tkSemi, ''';'' after the constant');
    Root.Kids += [N];
  end;
end;

procedure TPParser.ParseVarSec(Root: TNode);
var
  T: TToken;
  IsState: Boolean;
begin
  T := CurTok;
  IsState := T.Kind = tkState;
  if IsState then
    Advance
  else
    Expect(tkVar, '''var''');
  while Check(tkIdent) do
    ParseVarDecl(Root, IsState);
end;

procedure TPParser.ParseVarDecl(Owner: TNode; IsState: Boolean);
var
  T, NameTok: TToken;
  D: TNode;
begin
  T := CurTok;
  D := TNode.Create(nkDecl, T.Offset, T.Len);
  if IsState then
    D.Strs += ['state']
  else
    D.Strs += ['var'];
  repeat
    NameTok := Expect(tkIdent, 'variable name');
    D.Names += [NameTok.Name];
  until not Accept(tkComma);
  { Kids[0] is the type, Kids[1] the initial value; either may be nil,
    so both slots always exist. }
  SetLength(D.Kids, 2);
  if Accept(tkColon) then
    D.Kids[0] := ParseTypeRef;
  if Accept(tkAssign) then
    D.Kids[1] := ParseExpr;
  Expect(tkSemi, ''';'' after the declaration');
  Owner.Kids += [D];
end;

procedure TPParser.ParseRoutine(Root: TNode);
var
  T, NameTok: TToken;
  R, LV: TNode;
begin
  T := CurTok;
  Advance; // procedure or function
  NameTok := Expect(tkIdent, 'routine name');
  R := TNode.Create(nkRoutine, T.Offset,
    NameTok.Offset + NameTok.Len - T.Offset);
  R.Name := NameTok.Name;
  R.IsFunction := T.Kind = tkFunction;
  if Check(tkLParen) then
  begin
    Advance;
    ParseParams(R);
  end;
  if R.IsFunction then
  begin
    Expect(tkColon, ''':'' after the function name');
    R.RetTypeRef := ParseTypeRef;
  end;
  Expect(tkSemi, ''';'' after the routine header');
  if Check(tkVar) then
  begin
    Advance;
    LV := TNode.Create(nkLocalVars, T.Offset, T.Len);
    while Check(tkIdent) do
      ParseVarDecl(LV, False);
    R.Kids += [LV];
  end;
  R.Kids += [ParseBlock];
  Expect(tkSemi, ''';'' after the routine ''end''');
  Root.Kids += [R];
end;

procedure TPParser.ParseParams(Owner: TNode);
var
  PT, NameTok: TToken;
  P: TNode;
begin
  if not Check(tkRParen) then
    repeat
      PT := CurTok;
      P := TNode.Create(nkParam, PT.Offset, PT.Len);
      repeat
        NameTok := Expect(tkIdent, 'parameter name');
        P.Names += [NameTok.Name];
      until not Accept(tkComma);
      Expect(tkColon, ''':'' after the parameter name');
      P.Kids += [ParseTypeRef];
      Owner.Kids += [P];
    until not Accept(tkSemi);
      Expect(tkRParen, ') after the parameters');
end;

procedure TPParser.ParseComponent(Root: TNode);
var
  T, NameTok: TToken;
  C: TNode;
begin
  T := Expect(tkComponent, '''component''');
  NameTok := Expect(tkIdent, 'component name');
  C := TNode.Create(nkComponent, T.Offset,
    NameTok.Offset + NameTok.Len - T.Offset);
  C.Name := NameTok.Name;
  if Check(tkLParen) then
  begin
    Advance;
    ParseParams(C);
  end;
  Expect(tkSemi, ''';'' after the component header');
  C.Kids += [ParseView];
  Expect(tkSemi, ''';'' after the component view');
  Root.Kids += [C];
end;

function TPParser.ParseTypeRef: TNode;
var
  T: TToken;
  N: TNode;
begin
  if Check(tkArray) then
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkTypeRef, T.Offset, T.Len);
    N.Name := 'array';
    Expect(tkOf, '''of'' after ''array''');
    N.Kids += [ParseTypeRef];
  end
  else
  begin
    T := Expect(tkIdent, 'type name');
    N := TNode.Create(nkTypeRef, T.Offset, T.Len);
    N.Name := T.Name;
  end;
  Result := N;
end;

{ ------------------------------------------------------------------ }

