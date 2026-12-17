{ pascade - entry point and command line handling.

    pascade tokens file.pcd          print the tokens with positions
    pascade ast file.pcd             print the indented syntax tree
    pascade js file.pcd              print the program's JavaScript
    pascade check file.pcd           type-check only
    pascade build file.pcd [-o out]  create the self-contained HTML
    pascade run file.pcd             compile and run through Node
    pascade serve file.pcd [...]     server with live reload

  Exit codes: 0 success, 1 an error in the program, 2 bad arguments or
  a missing file, 3 a runtime error. Errors go to stderr.

  No input file may crash the compiler: every exception becomes a
  diagnostic. }
program pascade;

{$mode delphi}{$H+}

uses
  cthreads,
  SysUtils, Classes, process,
  PSource, PTokens, PLexer, PErrors, PAst, PParser,
  PTypes, PBuiltins, PChecker, PCodeGen, PBundler, PServer, PRuntime;

const
  Version = '0.1.0';

procedure Usage;
begin
  WriteLn(StdErr, 'pascade ' + Version + ' - a UI language with Object Pascal syntax');
  WriteLn(StdErr, '');
  WriteLn(StdErr, 'usage:');
  WriteLn(StdErr, '  pascade tokens file.pcd           print the tokens with positions');
  WriteLn(StdErr, '  pascade ast file.pcd              print the indented syntax tree');
  WriteLn(StdErr, '  pascade js file.pcd               print the program JavaScript');
  WriteLn(StdErr, '  pascade check file.pcd            type-check only');
  WriteLn(StdErr, '  pascade build file.pcd [-o out]   create the HTML file');
  WriteLn(StdErr, '  pascade run file.pcd              compile and run through Node');
  WriteLn(StdErr, '  pascade serve file.pcd            server with live reload');
end;

function LoadSource(const FileName: string): Boolean;
begin
  try
    Src := TSource.Load(FileName);
    Result := True;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'pascade: ' + E.Message);
      Result := False;
    end;
  end;
end;

{ --- tokens: every token with its position --- }
procedure CmdTokens;
var
  Lex: TLexer;
  T: TToken;
begin
  Lex := TLexer.Create(0, Src.Len, True);
  try
    repeat
      T := Lex.Next;
      if T.Kind = tkEOF then
        Break;
      WriteLn(Format('%d:%d: %-8s %s',
        [Src.LineOf(T.Offset), Src.ColOf(T.Offset),
         TokenKindName(T.Kind), T.Name]));
    until False;
  finally
    Lex.Free;
  end;
end;

{ --- ast: the indented syntax tree --- }
procedure CmdAst;
var
  P: TPParser;
  Root: TNode;
  Out: string;
begin
  InitBuiltins;
  P := TPParser.Create;
  try
    Root := P.ParseProgram;
    Out := '';
    PrintNode(Root, 0, Out);
    Write(Out);
  finally
    P.Free;
  end;
end;

{ --- check: parse and type-check --- }
function ParseProgramNode: TNode;
var
  P: TPParser;
begin
  InitBuiltins;
  P := TPParser.Create;
  try
    Result := P.ParseProgram;
  finally
    P.Free;
  end;
end;

procedure CmdCheck;
var
  Root: TNode;
begin
  Root := ParseProgramNode;
  CheckProgram(Root);
  if ErrorCount > 0 then
    Halt(1);
end;

{ --- js: the program's JavaScript, without the runtime --- }
procedure CmdJs;
var
  Root: TNode;
  Js: string;
begin
  Root := ParseProgramNode;
  CheckProgram(Root);
  if ErrorCount > 0 then
    Halt(1);
  GenerateJs(Root, Js);
  Write(Js);
end;

{ --- build: one self-contained HTML file --- }
procedure CmdBuild;
var
  Root: TNode;
  Js, Html, OutPath: string;
  I: Integer;
begin
  Root := ParseProgramNode;
  CheckProgram(Root);
  if ErrorCount > 0 then
    Halt(1);
  GenerateJs(Root, Js);
  Bundle(Root.Name, Js, False, Html);
  { default: next to the source, with a .html extension }
  OutPath := ChangeFileExt(Src.FileName, '.html');
  I := 3;
  while I <= ParamCount do
  begin
    if SameText(ParamStr(I), '-o') and (I < ParamCount) then
      OutPath := ParamStr(I + 1);
    Inc(I);
  end;
  WriteTextFile(OutPath, Html);
  WriteLn('built ' + OutPath);
end;

{ --- serve: a server with live reload --- }
procedure CmdServe;
var
  Port: Integer;
  Lan: Boolean;
  I: Integer;
begin
  Port := 8080;
  Lan := False;
  I := 3;
  while I <= ParamCount do
  begin
    if SameText(ParamStr(I), '--port') and (I < ParamCount) then
    begin
      if not TryStrToInt(ParamStr(I + 1), Port) then
      begin
        WriteLn(StdErr, 'pascade: --port needs a number');
        Halt(2);
      end;
      Inc(I);
    end
    else if SameText(ParamStr(I), '--lan') then
      Lan := True;
    Inc(I);
  end;
  ServeProgram(Src.FileName, Port, Lan);
end;

{ --- run: compile and run through Node; console programs only --- }
procedure CmdRun;
var
  Root: TNode;
  Js, Path, Cmd: string;
  P: TProcess;
  Status: Integer;
begin
  Root := ParseProgramNode;
  CheckProgram(Root);
  if ErrorCount > 0 then
    Halt(1);
  if IsUiProgram(Root) then
  begin
    WriteLn(StdErr, 'pascade: run works for console programs; ' +
      Src.FileName + ' has a view');
    WriteLn(StdErr, 'hint: use "pascade serve ' +
      ExtractFileName(Src.FileName) + '" to see it in the browser');
    Halt(2);
  end;
  GenerateJs(Root, Js);
  Path := GetTempDir + 'pascade_run_' +
    ChangeFileExt(ExtractFileName(Src.FileName), '') + '.js';
  WriteTextFile(Path, RuntimeJS + #10 + Js);
  try
    P := TProcess.Create(nil);
    try
      { through /bin/sh so that node is found on the PATH }
      P.Executable := '/bin/sh';
      P.Parameters.Add('-c');
      P.Parameters.Add('node ' + QuotedStr(Path));
      P.Options := [];
      P.Execute;
      P.WaitOnExit;
      Status := P.ExitStatus;
    finally
      P.Free;
    end;
  finally
    DeleteFile(Path);
  end;
  Halt(Status);
end;

var
  Cmd: string;
begin
  ErrorCount := 0;
  if ParamCount < 2 then
  begin
    Usage;
    Halt(2);
  end;
  Cmd := LowerCase(ParamStr(1));
  if not LoadSource(ParamStr(2)) then
    Halt(2);
  try
    if Cmd = 'tokens' then
      CmdTokens
    else if Cmd = 'ast' then
      CmdAst
    else if Cmd = 'check' then
      CmdCheck
    else if Cmd = 'js' then
      CmdJs
    else if Cmd = 'build' then
      CmdBuild
    else if Cmd = 'run' then
      CmdRun
    else if Cmd = 'serve' then
      CmdServe
    else
    begin
      WriteLn(StdErr, 'pascade: unknown command ''' + Cmd + '''');
      Usage;
      Halt(2);
    end;
  except
    on E: ECompileError do
      Halt(1); // the diagnostic was already printed
    on E: Exception do
    begin
      WriteLn(StdErr, 'pascade: unexpected internal error: ' + E.Message);
      Halt(1);
    end;
  end;
end.
