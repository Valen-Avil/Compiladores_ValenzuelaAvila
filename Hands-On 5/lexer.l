%{
#include "parser.tab.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int lex_errors = 0;

/* helpers for #include and #define parsing */
static char inc_buf[128];
static char def_name[64];
static char def_val[64];
%}

%option yylineno
%option noyywrap

DIGIT   [0-9]
LETTER  [a-zA-Z_]
ALNUM   [a-zA-Z0-9_]
WS      [ \t\r]

%%

{WS}+               { /* skip */ }
\n                  { /* yylineno auto */ }

"//"[^\n]*          { /* single-line comment */ }

"/*"                {
    int c;
    while ((c = input()) != EOF) {
        if (c == '\n') { /* yylineno tracks it */ }
        if (c == '*') {
            int d = input();
            if (d == '/') break;
            unput(d);
        }
    }
}

"#include"          {
    /* skip whitespace then read <lib.h> or "lib.h" */
    int c;
    while ((c = input()) == ' ' || c == '\t');
    int i = 0;
    if (c == '<') {
        while ((c = input()) != '>' && c != EOF && i < 127)
            inc_buf[i++] = c;
    } else if (c == '"') {
        while ((c = input()) != '"' && c != EOF && i < 127)
            inc_buf[i++] = c;
    }
    inc_buf[i] = '\0';
    strncpy(yylval.sval, inc_buf, 255);
    return INCLUDE;
}

"#define"           {
    int c, i;
    int saved_line = yylineno;   /* save before consuming newline */
    /* skip whitespace */
    while ((c = input()) == ' ' || c == '\t');
    /* read name */
    i = 0;
    while (c != ' ' && c != '\t' && c != EOF && c != '\n' && i < 63) {
        def_name[i++] = c;
        c = input();
    }
    def_name[i] = '\0';
    /* skip whitespace */
    while (c == ' ' || c == '\t') c = input();
    /* read value (stop before newline) */
    i = 0;
    while (c != '\n' && c != '\r' && c != EOF && i < 63) {
        def_val[i++] = c;
        c = input();
    }
    def_val[i] = '\0';
    /* put newline back so flex counts it for yylineno */
    if (c == '\n' || c == '\r') unput(c);
    strncpy(yylval.define_val.name,  def_name, 63);
    strncpy(yylval.define_val.value, def_val,  63);
    yylval.define_val.line = saved_line;
    return DEFINE;
}

"int"               { return INT; }
"double"            { return DOUBLE; }
"const"             { return CONST; }
"return"            { return RETURN; }
"if"                { return IF; }
"else"              { return ELSE; }
"while"             { return WHILE; }
"for"               { return FOR; }
"main"              { strncpy(yylval.sval, yytext, 63); return MAIN; }

{LETTER}{ALNUM}*    { strncpy(yylval.sval, yytext, 63); yylval.sval[63] = '\0'; return ID; }

{DIGIT}+"."{DIGIT}+ { yylval.dval = atof(yytext); return FLOAT_LIT; }
{DIGIT}+            { yylval.ival = atoi(yytext); return INT_LIT; }

\"([^\"\\]|\\.)*\"  { strncpy(yylval.sval, yytext, 255); yylval.sval[255] = '\0'; return STRING_LIT; }

"=="                { return EQ; }
"!="                { return NEQ; }
"<="                { return LE; }
">="                { return GE; }
"<"                 { return LT; }
">"                 { return GT; }
"&&"                { return AND; }
"||"                { return OR; }
"!"                 { return NOT; }

"+"                 { return PLUS; }
"-"                 { return MINUS; }
"*"                 { return TIMES; }
"/"                 { return DIV; }
"="                 { return ASSIGN; }
"("                 { return LPAREN; }
")"                 { return RPAREN; }
"{"                 { return LBRACE; }
"}"                 { return RBRACE; }
";"                 { return SEMICOLON; }
","                 { return COMMA; }

.                   {
    fprintf(stderr, "Error lexico en linea %d: caracter no reconocido '%s'\n", yylineno, yytext);
    lex_errors++;
}

%%
