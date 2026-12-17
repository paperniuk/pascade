{ ParseExpr.inc - part of unit PParser (src/parser).
  Included by PParser.pas. Holds the expression bodies only;
  no unit header and no uses of its own. }
{ expressions                                                         }

function TPParser.ParseExprInner: TNode;
var
  T: TToken;
  N: TNode;
begin
  { if as an expression: if Cond then A else B }
  if Check(tkIf) then
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkIfExpr, T.Offset, T.Len);
    N.Kids += [ParseExpr];
    Expect(tkThen, '''then'' in the if expression');
    N.Kids += [ParseExpr];
    Expect(tkElse, '''else'' in the if expression');
    N.Kids += [ParseExpr];
    Result := N;
    Exit;
  end;
  Result := ParseOr;
end;

function TPParser.ParseOr: TNode;
var
  T: TToken;
  N: TNode;
begin
  Result := ParseAnd;
  while Check(tkOr) do
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkBin, T.Offset, T.Len);
    N.Name := 'or';
    N.Kids += [Result, ParseAnd];
    Result := N;
  end;
end;

function TPParser.ParseAnd: TNode;
var
  T: TToken;
  N: TNode;
begin
  Result := ParseNot;
  while Check(tkAnd) do
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkBin, T.Offset, T.Len);
    N.Name := 'and';
    N.Kids += [Result, ParseNot];
    Result := N;
  end;
end;

function TPParser.ParseNot: TNode;
var
  T: TToken;
  N: TNode;
begin
  if Check(tkNot) then
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkNot, T.Offset, T.Len);
    N.Kids += [ParseNot];
    Result := N;
  end
  else
    Result := ParseCompare;
end;

function TPParser.ParseCompare: TNode;
var
  Ops: array of TTokenKind;
  OpTok: array of TToken;
  Operands: array of TNode;
  I: Integer;
  First: Boolean;
  T: TToken;
  N: TNode;
begin
  Operands += [ParseSum];
  while CurTok.Kind in [tkEq, tkNe, tkLt, tkLe, tkGt, tkGe] do
  begin
    T := CurTok;
    Ops += [T.Kind];
    OpTok += [T];
    Advance;
    Operands += [ParseSum];
  end;
  if High(Ops) < 0 then
    Exit(Operands[0]);
  if High(Ops) = 0 then
  begin
    N := TNode.Create(nkBin, OpTok[0].Offset, OpTok[0].Len);
    N.Name := OpTok[0].Name;
    N.Kids += [Operands[0], Operands[1]];
    Exit(N);
  end;
  { a chain: all operators must point the same way; = and <> cannot
    chain at all }
  for I := 0 to High(Ops) do
    if Ops[I] in [tkEq, tkNe] then
      Die('= and <> cannot be chained; compare one pair at a time',
        'use and to combine two comparisons',
        OpTok[I].Offset, OpTok[I].Len);
  First := Ops[0] in [tkLt, tkLe];
  for I := 1 to High(Ops) do
    if (Ops[I] in [tkLt, tkLe]) <> First then
      Die('a chain of comparisons must use one direction: all ''<'' and ' +
        '''<='', or all ''>'' and ''>=''',
        '', OpTok[I].Offset, OpTok[I].Len);
  N := TNode.Create(nkChain, OpTok[0].Offset,
    OpTok[High(OpTok)].Offset + OpTok[High(OpTok)].Len - OpTok[0].Offset);
  N.Name := OpTok[0].Name;
  { every operator of the chain, in order, for the code generator }
  for I := 0 to High(OpTok) do
    N.Strs += [OpTok[I].Name];
  for I := 0 to High(Operands) do
    N.Kids += [Operands[I]];
  Result := N;
end;

function TPParser.ParseSum: TNode;
var
  T: TToken;
  N: TNode;
begin
  Result := ParseTerm;
  while CurTok.Kind in [tkPlus, tkMinus] do
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkBin, T.Offset, T.Len);
    N.Name := T.Name;
    N.Kids += [Result, ParseTerm];
    Result := N;
  end;
end;

function TPParser.ParseTerm: TNode;
var
  T: TToken;
  N: TNode;
begin
  Result := ParseUnary;
  while CurTok.Kind in [tkStar, tkSlash, tkDiv, tkMod] do
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkBin, T.Offset, T.Len);
    N.Name := T.Name;
    N.Kids += [Result, ParseUnary];
    Result := N;
  end;
end;

function TPParser.ParseUnary: TNode;
var
  T: TToken;
  N: TNode;
begin
  if Check(tkMinus) then
  begin
    T := CurTok;
    Advance;
    N := TNode.Create(nkNeg, T.Offset, T.Len);
    N.Kids += [ParseUnary];
    Result := N;
  end
  else
    Result := ParsePostfix;
end;

function TPParser.ParsePostfix: TNode;
var
  T, NameTok: TToken;
  L, F, E, I: TNode;
begin
  L := ParsePrimary;
  while Check(tkDot) or Check(tkLBrack) do
    if Check(tkDot) then
    begin
      T := CurTok;
      Advance;
      NameTok := Expect(tkIdent, 'field name after ''.''');
      F := TNode.Create(nkFieldAcc, T.Offset, T.Len);
      F.Name := NameTok.Name;
      F.Kids += [L];
      L := F;
    end
    else
    begin
      T := CurTok;
      Advance; // [
      E := ParseExpr;
      Expect(tkRBrack, ''']''');
      I := TNode.Create(nkIndex, T.Offset, T.Len);
      I.Kids += [L, E];
      L := I;
    end;
  Result := L;
end;

function TPParser.ParsePrimary: TNode;
var
  T, NameTok: TToken;
  N, E: TNode;
begin
  T := CurTok;
  case T.Kind of
    tkInt:
      begin
        Advance;
        N := TNode.Create(nkInt, T.Offset, T.Len);
        N.IntVal := T.IntVal;
      end;

    tkReal:
      begin
        Advance;
        N := TNode.Create(nkReal, T.Offset, T.Len);
        N.RealVal := T.RealVal;
      end;

    tkString:
      begin
        Advance;
        N := ParseEmbeddedString(T);
      end;

    tkTrue, tkFalse:
      begin
        Advance;
        N := TNode.Create(nkBool, T.Offset, T.Len);
        N.Name := LowerCase(T.Name);
      end;

    tkLParen:
      begin
        Advance;
        E := ParseExpr;
      Expect(tkRParen, ')');
        N := E; // parentheses need no node of their own
      end;

    tkLBrack:
      begin
        Advance;
        N := TNode.Create(nkArrayLit, T.Offset, T.Len);
        if not Check(tkRBrack) then
          repeat
            N.Kids += [ParseExpr];
          until not Accept(tkComma);
        Expect(tkRBrack, ''']''');
      end;

    tkIdent:
      begin
        Advance;
        if Check(tkLParen) and (PeekTok(1).Kind = tkIdent) and
          (PeekTok(2).Kind = tkColon) then
        begin
          { record constructor: TTodo(Title: 'Milk', Done: False).
            It differs from a call by the tokens Ident ':' inside. }
          N := TNode.Create(nkRecordInit, T.Offset, T.Len);
          N.Name := T.Name;
          Advance; // (
          if not Check(tkRParen) then
            repeat
              NameTok := Expect(tkIdent, 'field name in the record constructor');
              N.Names += [NameTok.Name];
              Expect(tkColon, ''':'' after the field name');
              N.Kids += [ParseExpr];
            until not Accept(tkComma);
      Expect(tkRParen, ') after the record fields');
        end
        else if Check(tkLParen) then
        begin
          { a call }
          N := TNode.Create(nkCall, T.Offset, T.Len);
          N.Name := T.Name;
          N.Strs += ['call'];
          Advance; // (
          if not Check(tkRParen) then
            repeat
              N.Kids += [ParseExpr];
            until not Accept(tkComma);
      Expect(tkRParen, ') after the arguments');
        end
        else
        begin
          N := TNode.Create(nkIdent, T.Offset, T.Len);
          N.Name := T.Name;
        end;
      end;

  else
    Die('expected an expression but found ' + TokDesc(CurTok),
      '', CurTok.Offset, CurTok.Len);
    N := nil; // unreachable
  end;
  Result := N;
end;

function TPParser.ParseEmbeddedString(Tok: TToken): TNode;
{ Turns the parts of a string literal into one node: Strs holds the
  literal texts (always one more than Kids), Kids the parsed
  expressions. Each expression is lexed and parsed on its own byte
  range of the original file, so its positions are the real ones.
  String literals inside an embedded expression are refused by the
  sub-lexer. }
var
  I: Integer;
  Seg: TSeg;
  Sub: TPParser;
  N, E: TNode;
begin
  N := TNode.Create(nkStr, Tok.Offset, Tok.Len);
  for I := 0 to High(Tok.Segs) do
  begin
    Seg := Tok.Segs[I];
    if Seg.Kind = skText then
      N.Strs += [Seg.Text]
    else
    begin
      Sub := TPParser.CreateWithLex(TLexer.Create(Seg.Start, Seg.Finish, False));
      try
        E := Sub.ParseExprTop;
      finally
        Sub.Free;
      end;
      N.Kids += [E];
    end;
  end;
  if High(N.Strs) < 0 then
    N.Strs += ['']; // an empty string literal
  Result := N;
end;


