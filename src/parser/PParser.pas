{ PParser - hand-written recursive descent parser for the whole grammar
  of SPEC.md section 5.3.

  One function per grammar rule. The parser keeps one token of
  read-ahead (FBuf) so it can look at the token after the current one,
  which the grammar needs in several places:

    - '; else'   (a semicolon may stand before else)
    - the for header: to/downto or in, and the contextual word step
    - record constructors  TTodo(Title: 'x')  versus calls  F(x)
    - widget main argument versus property (Ident followed by :=)

  Parsing stops at the first error: everything goes through Die, which
  prints a diagnostic and raises ECompileError.

  For better "missing end" messages the parser keeps a stack of the
  blocks it has open (block, view, widget, record). }
unit PParser;

{$mode delphi}{$H+}

interface

uses
  SysUtils, PSource, PTokens, PLexer, PErrors, PAst, PTypes, PBuiltins;

type
  TPParser = class
  private
    FLex: TLexer;
    FBuf: array of TToken;      // read-ahead buffer, FBuf[0] is current
    type
      TOpenBlock = record
        Desc: string;           // 'block', 'view', 'widget ''Button'''
        Offset: Integer;
      end;
    var
      FOpen: array of TOpenBlock;
    FDepth: Integer;      // nesting depth, for the depth limit
    function PeekTok(N: Integer): TToken;
    function CurTok: TToken;
    procedure Advance;
    function Check(K: TTokenKind): Boolean;
    function Accept(K: TTokenKind): Boolean;
    function Expect(K: TTokenKind; const What: string): TToken;
    procedure PushOpen(const Desc: string; Offset: Integer);
    procedure PopOpen;
    procedure ExpectEnd;
    { sections }
    procedure ParseTypeSec(Root: TNode);
    function ParseFieldList: TNode;
    procedure ParseConstSec(Root: TNode);
    procedure ParseVarSec(Root: TNode);
    procedure ParseVarDecl(Owner: TNode; IsState: Boolean);
    procedure ParseRoutine(Root: TNode);
    procedure ParseParams(Owner: TNode);
    procedure ParseComponent(Root: TNode);
    function ParseTypeRef: TNode;
    { statements }
    function ParseBlock: TNode;
    procedure ParseStmtListInto(B: TNode);
    procedure CheckStatementTerminator;
    function ParseStmt: TNode;
    function ParseStmtInner: TNode;
    function ParseForHead: TNode;
    { view }
    function ParseView: TNode;
    function ParseViewItem: TNode;
    function ParseViewItemInner: TNode;
    function ParseViewBranch: TNode;
    function ParseWidget: TNode;
    { expressions }
    function ParseExpr: TNode;
    function ParseExprInner: TNode;
    procedure EnterDepth(const What: string);
    procedure LeaveDepth;
    function ParseOr: TNode;
    function ParseAnd: TNode;
    function ParseNot: TNode;
    function ParseCompare: TNode;
    function ParseSum: TNode;
    function ParseTerm: TNode;
    function ParseUnary: TNode;
    function ParsePostfix: TNode;
    function ParsePrimary: TNode;
    function ParseEmbeddedString(Tok: TToken): TNode;
  public
    constructor Create;
    constructor CreateWithLex(ALex: TLexer);
    destructor Destroy; override;
    function ParseProgram: TNode;
    { parses exactly one expression and requires the end of the range
      after it; used for the expressions inside string literals }
    function ParseExprTop: TNode;
  end;

function TokDesc(const T: TToken): string;

implementation

function TokDesc(const T: TToken): string;
begin
  case T.Kind of
    tkEOF: Result := 'end of file';
    tkIdent: Result := 'identifier ''' + T.Name + '''';
    tkInt: Result := 'integer ' + T.Name;
    tkReal: Result := 'real ' + T.Name;
    tkString: Result := 'string literal';
  else
    Result := '''' + T.Name + '''';
  end;
end;

function ExprStarts(K: TTokenKind): Boolean;
{ Can a token begin an expression? Used to tell a widget's main
  argument from its first property, and to allow 'print' with no args. }
begin
  Result := K in [tkInt, tkReal, tkString, tkTrue, tkFalse, tkIdent,
    tkLParen, tkLBrack, tkMinus, tkNot, tkIf];
end;

function CanStartViewItem(K: TTokenKind): Boolean;
begin
  Result := K in [tkIdent, tkIf, tkFor];
end;

function StmtStarts(K: TTokenKind): Boolean;
begin
  Result := K in [tkBegin, tkIf, tkWhile, tkRepeat, tkFor, tkVar,
    tkPrint, tkBreak, tkContinue, tkExit, tkIdent];
end;

constructor TPParser.Create;
begin
  CreateWithLex(TLexer.Create(0, Src.Len, True));
end;

constructor TPParser.CreateWithLex(ALex: TLexer);
begin
  inherited Create;
  FLex := ALex;
  SetLength(FBuf, 0);
  SetLength(FOpen, 0);
end;

destructor TPParser.Destroy;
begin
  FLex.Free;
  inherited Destroy;
end;

function TPParser.PeekTok(N: Integer): TToken;
begin
  while Length(FBuf) <= N do
  begin
    SetLength(FBuf, Length(FBuf) + 1);
    FBuf[High(FBuf)] := FLex.Next;
  end;
  Result := FBuf[N];
end;

function TPParser.CurTok: TToken;
begin
  Result := PeekTok(0);
end;

procedure TPParser.Advance;
begin
  PeekTok(0); // make sure the buffer is filled
  Delete(FBuf, 0, 1); // dynamic arrays are 0-based
end;

function TPParser.Check(K: TTokenKind): Boolean;
begin
  Result := CurTok.Kind = K;
end;

function TPParser.Accept(K: TTokenKind): Boolean;
begin
  if Check(K) then
  begin
    Advance;
    Result := True;
  end
  else
    Result := False;
end;

function TPParser.Expect(K: TTokenKind; const What: string): TToken;
begin
  Result := CurTok;
  if Result.Kind <> K then
    Die('expected ' + What + ' but found ' + TokDesc(Result),
      '', Result.Offset, Result.Len);
  Advance;
end;

procedure TPParser.PopOpen;
begin
  if Length(FOpen) > 0 then
    SetLength(FOpen, Length(FOpen) - 1);
end;

procedure TPParser.PushOpen(const Desc: string; Offset: Integer);
begin
  SetLength(FOpen, Length(FOpen) + 1);
  FOpen[High(FOpen)].Desc := Desc;
  FOpen[High(FOpen)].Offset := Offset;
end;

procedure TPParser.ExpectEnd;
{ Consumes 'end' and pops the block stack, or explains which block was
  left open and where it started. }
var
  F: TOpenBlock;
  T: TToken;
begin
  if Accept(tkEnd) then
  begin
    PopOpen;
    Exit;
  end;
  T := CurTok;
  if Length(FOpen) > 0 then
    F := FOpen[High(FOpen)]
  else
  begin
    F.Desc := 'block';
    F.Offset := T.Offset;
  end;
  Die('expected ''end'' to close ' + F.Desc + ' (started at line ' +
    IntToStr(Src.LineOf(F.Offset)) + ') but found ' + TokDesc(T),
    '', T.Offset, T.Len);
end;

{ ------------------------------------------------------------------ }
{ the depth limit                                                     }

const
  MaxDepth = 1000;

procedure TPParser.EnterDepth(const What: string);
begin
  Inc(FDepth);
  if FDepth > MaxDepth then
    Die('the program is nested too deeply: more than ' +
      IntToStr(MaxDepth) + ' levels of ' + What,
      'split the work into routines or components',
      CurTok.Offset, CurTok.Len);
end;

procedure TPParser.LeaveDepth;
begin
  Dec(FDepth);
end;

{ Each recursive entry point counts its depth and leaves again on the
  way out, so deep input ends in a diagnostic instead of a crash. }

function TPParser.ParseExpr: TNode;
begin
  EnterDepth('expression');
  Result := ParseExprInner;
  LeaveDepth;
end;

function TPParser.ParseStmt: TNode;
begin
  EnterDepth('statement');
  Result := ParseStmtInner;
  LeaveDepth;
end;

function TPParser.ParseViewItem: TNode;
begin
  EnterDepth('view item');
  Result := ParseViewItemInner;
  LeaveDepth;
end;

{ ------------------------------------------------------------------ }
{$I ParseDecls.inc}
{$I ParseStmts.inc}
{$I ParseView.inc}
{$I ParseExpr.inc}

end.
