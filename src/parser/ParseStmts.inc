{ ParseStmts.inc - part of unit PParser (src/parser).
  Included by PParser.pas. Holds the statement bodies only;
  no unit header and no uses of its own. }
{ statements                                                          }

function TPParser.ParseBlock: TNode;
var
  T: TToken;
  B: TNode;
begin
  T := Expect(tkBegin, '''begin''');
  PushOpen('block', T.Offset);
  B := TNode.Create(nkBlock, T.Offset, T.Len);
  ParseStmtListInto(B);
  ExpectEnd;
  Result := B;
end;

procedure TPParser.CheckStatementTerminator;
{ After a statement the next token must be ';' (the separator), the
  end of the enclosing block ('end' or 'until'), or the end of the
  file. If a statement follows without a ';', say so plainly. Any
  other token is not a statement either: return quietly and let
  ExpectEnd name the block that is still open. }
var
  T: TToken;
begin
  case CurTok.Kind of
    tkSemi, tkEnd, tkUntil, tkEOF: ;
  else
    if not StmtStarts(CurTok.Kind) then
      Exit;
    T := CurTok;
    Die('expected '';'' after the statement but found ' + TokDesc(T),
      'a statement is terminated by '';''', T.Offset, T.Len);
  end;
end;

procedure TPParser.ParseStmtListInto(B: TNode);
{ An optional statement, then zero or more of: a semicolon and an
  optional statement. Empty statements between two semicolons are
  allowed, and the list may be empty. }
begin
  if StmtStarts(CurTok.Kind) then
  begin
    B.Kids += [ParseStmt];
    CheckStatementTerminator;
  end;
  while Check(tkSemi) do
  begin
    Advance;
    if StmtStarts(CurTok.Kind) then
    begin
      B.Kids += [ParseStmt];
      CheckStatementTerminator;
    end;
  end;
end;

function TPParser.ParseStmtInner: TNode;
var
  T, T2, NameTok: TToken;
  N, L, E, F, I, B: TNode;
  PostfixUsed: Boolean;
begin
  T := CurTok;
  case T.Kind of
    tkBegin:
      Result := ParseBlock;

    tkIf:
      begin
        Advance;
        N := TNode.Create(nkIf, T.Offset, T.Len);
        N.Kids += [ParseExpr];
        Expect(tkThen, '''then''');
        N.Kids += [ParseStmt];
        { '; else' is allowed: the semicolon belongs to the statement
          list unless an else follows. else binds to the nearest if. }
        if Check(tkSemi) and (PeekTok(1).Kind = tkElse) then
          Advance;
        if Check(tkElse) then
        begin
          Advance;
          N.Kids += [ParseStmt];
        end;
        Result := N;
      end;

    tkWhile:
      begin
        Advance;
        N := TNode.Create(nkWhile, T.Offset, T.Len);
        N.Kids += [ParseExpr];
        Expect(tkDo, '''do''');
        N.Kids += [ParseStmt];
        Result := N;
      end;

    tkRepeat:
      begin
        Advance;
        N := TNode.Create(nkRepeat, T.Offset, T.Len);
        B := TNode.Create(nkBlock, T.Offset, T.Len);
        ParseStmtListInto(B);
        N.Kids += [B];
        Expect(tkUntil, '''until''');
        N.Kids += [ParseExpr];
        Result := N;
      end;

    tkFor:
      begin
        N := ParseForHead;
        N.Kids += [ParseStmt];
        Result := N;
      end;

    tkVar:
      begin
        Advance;
        N := TNode.Create(nkInlineVar, T.Offset, T.Len);
        T2 := Expect(tkIdent, 'variable name after ''var''');
        N.Name := T2.Name;
        SetLength(N.Kids, 2);
        if Accept(tkColon) then
          N.Kids[0] := ParseTypeRef;
        if Accept(tkAssign) then
          N.Kids[1] := ParseExpr;
        Result := N;
      end;

    tkPrint:
      begin
        Advance;
        N := TNode.Create(nkPrint, T.Offset, T.Len);
        if ExprStarts(CurTok.Kind) then
          repeat
            N.Kids += [ParseExpr];
          until not Accept(tkComma);
        Result := N;
      end;

    tkBreak:
      begin
        Advance;
        Result := TNode.Create(nkBreak, T.Offset, T.Len);
      end;

    tkContinue:
      begin
        Advance;
        Result := TNode.Create(nkContinue, T.Offset, T.Len);
      end;

    tkExit:
      begin
        Advance;
        N := TNode.Create(nkExit, T.Offset, T.Len);
        if Accept(tkLParen) then
        begin
          N.Kids += [ParseExpr];
      Expect(tkRParen, ') after the exit value');
        end;
        Result := N;
      end;

    tkIdent:
      begin
        Advance;
        if Check(tkLParen) then
        begin
          { a call: F() or F(A, B) }
          N := TNode.Create(nkCall, T.Offset, T.Len);
          N.Name := T.Name;
          N.Strs += ['call'];
          Advance; // (
          if not Check(tkRParen) then
            repeat
              N.Kids += [ParseExpr];
            until not Accept(tkComma);
      Expect(tkRParen, ') after the arguments');
          Result := N;
        end
        else
        begin
          { assignment, or a bare call of a routine without parameters }
          L := TNode.Create(nkIdent, T.Offset, T.Len);
          L.Name := T.Name;
          PostfixUsed := False;
          while Check(tkDot) or Check(tkLBrack) do
            if Check(tkDot) then
            begin
              T2 := CurTok;
              Advance;
              NameTok := Expect(tkIdent, 'field name after ''.''');
              F := TNode.Create(nkFieldAcc, T2.Offset,
                NameTok.Offset + NameTok.Len - T2.Offset);
              F.Name := NameTok.Name;
              F.Kids += [L];
              L := F;
              PostfixUsed := True;
            end
            else
            begin
              T2 := CurTok;
              Advance; // [
              E := ParseExpr;
              Expect(tkRBrack, ''']''');
              I := TNode.Create(nkIndex, T2.Offset, T.Len);
              I.Kids += [L, E];
              L := I;
              PostfixUsed := True;
            end;
          if Check(tkAssign) then
          begin
            Advance;
            N := TNode.Create(nkAssign, T.Offset, T.Len);
            N.Kids += [L, ParseExpr];
            Result := N;
          end
          else if Check(tkEq) then
            Die('use '':='' for assignment, found ''=''',
              'in Pascade an assignment is written with '':=''',
              CurTok.Offset, CurTok.Len)
          else if PostfixUsed then
            Die('expected '':='' in the assignment but found ' +
              TokDesc(CurTok), '', CurTok.Offset, CurTok.Len)
          else
          begin
            N := TNode.Create(nkCall, T.Offset, T.Len);
            N.Name := T.Name;
            N.Strs += ['bare'];
            Result := N;
          end;
        end;
      end;

  else
    Die('expected a statement but found ' + TokDesc(CurTok),
      '', CurTok.Offset, CurTok.Len);
    Result := nil; // unreachable
  end;
end;

function TPParser.ParseForHead: TNode;
{ Both for forms, without the body:
    for I := A to B [step C] do
    for Item [, I] in List do
  The caller adds the body as the last child. }
var
  T, T2: TToken;
  N: TNode;
begin
  T := Expect(tkFor, '''for''');
  T2 := Expect(tkIdent, 'loop variable name');
  { the current token is now the one after the loop variable }
  if CurTok.Kind = tkAssign then
  begin
    N := TNode.Create(nkForTo, T.Offset, T2.Offset + T2.Len - T.Offset);
    N.Names += [T2.Name];
    Advance; // :=
    N.Kids += [ParseExpr]; // from
    if Check(tkTo) then
      N.Strs += ['to']
    else if Check(tkDownto) then
      N.Strs += ['downto']
    else
      Die('expected ''to'' or ''downto'' in the for loop but found ' +
        TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
    Advance;
    N.Kids += [ParseExpr]; // to
    { step is a contextual word: an ordinary identifier everywhere
      except here, right after the upper bound }
    if (CurTok.Kind = tkIdent) and SameText(CurTok.Name, 'step') then
    begin
      Advance;
      N.Strs += ['step'];
      N.Kids += [ParseExpr];
    end;
    Expect(tkDo, '''do'' after the for header');
  end
  else
  begin
    N := TNode.Create(nkForIn, T.Offset, T2.Offset + T2.Len - T.Offset);
    N.Names += [T2.Name, ''];
    if Accept(tkComma) then
      N.Names[1] := Expect(tkIdent, 'index name after '',''').Name;
    Expect(tkIn, '''in'' in the for loop');
    N.Kids += [ParseExpr]; // list
    Expect(tkDo, '''do'' after the for header');
  end;
  Result := N;
end;

{ ------------------------------------------------------------------ }

