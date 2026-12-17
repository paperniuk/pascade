{ PTokens - the token record and the keyword table.

  The lexer produces tokens; every token knows where it starts in the
  source (byte offset) and how many bytes it spans, so diagnostics can
  underline it. }
unit PTokens;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

type
  TTokenKind = (
    tkEOF, tkIdent, tkInt, tkReal, tkString,
    { keywords }
    tkProgram, tkType, tkRecord, tkConst, tkVar, tkState, tkProcedure,
    tkFunction, tkComponent, tkView, tkBegin, tkEnd, tkIf, tkThen,
    tkElse, tkFor, tkTo, tkDownto, tkIn, tkDo, tkWhile, tkRepeat,
    tkUntil, tkPrint, tkAnd, tkOr, tkNot, tkDiv, tkMod, tkArray,
    tkOf, tkTrue, tkFalse, tkBreak, tkContinue, tkExit,
    { punctuation }
    tkLParen, tkRParen, tkLBrack, tkRBrack, tkComma, tkSemi, tkColon,
    tkAssign, tkEq, tkNe, tkLt, tkLe, tkGt, tkGe,
    tkPlus, tkMinus, tkStar, tkSlash, tkDot);

  TSegKind = (skText, skExpr);

  TSeg = record
    Kind: TSegKind;
    Text: string;              { literal text, already unescaped }
    Start, Finish: Integer;    { byte range of the expression between the braces }
  end;

  TToken = record
    Kind: TTokenKind;
    Offset: Integer;           // 0-based byte offset in the source
    Len: Integer;              // byte length
    Name: string;              // identifier text as written, or the operator
    IntVal: Int64;
    RealVal: Double;
    Segs: array of TSeg;       // string literals: parts and {expressions}
  end;

function TokenKindName(K: TTokenKind): string;
function KeywordKind(const Word: string): TTokenKind; // tkIdent if not a keyword

const
  KeywordCount = 36;

const
  Keywords: array[0..KeywordCount - 1] of string = (
    'program', 'type', 'record', 'const', 'var', 'state', 'procedure',
    'function', 'component', 'view', 'begin', 'end', 'if', 'then',
    'else', 'for', 'to', 'downto', 'in', 'do', 'while', 'repeat',
    'until', 'print', 'and', 'or', 'not', 'div', 'mod', 'array', 'of',
    'true', 'false', 'break', 'continue', 'exit');

implementation

function TokenKindName(K: TTokenKind): string;
const
  Names: array[TTokenKind] of string = (
    'EOF', 'IDENT', 'INT', 'REAL', 'STRING',
    'program', 'type', 'record', 'const', 'var', 'state', 'procedure',
    'function', 'component', 'view', 'begin', 'end', 'if', 'then',
    'else', 'for', 'to', 'downto', 'in', 'do', 'while', 'repeat',
    'until', 'print', 'and', 'or', 'not', 'div', 'mod', 'array', 'of',
    'true', 'false', 'break', 'continue', 'exit',
    '(' , ')', '[', ']', ',', ';', ':', ':=', '=', '<>', '<', '<=',
    '>', '>=', '+', '-', '*', '/', '.');
begin
  Result := Names[K];
end;

function KeywordKind(const Word: string): TTokenKind;
var
  I: Integer;
begin
  for I := 0 to KeywordCount - 1 do
    if SameText(Keywords[I], Word) then
    begin
      { Keywords[] order matches TTokenKind from tkProgram on. }
      Result := TTokenKind(Ord(tkProgram) + I);
      Exit;
    end;
  Result := tkIdent;
end;

end.
