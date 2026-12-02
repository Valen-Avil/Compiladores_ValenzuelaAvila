%code requires {
    typedef struct { char name[64]; char value[64]; int line; } DefineVal;
}

%{
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int  yylineno;
extern int  yylex(void);
extern FILE *yyin;

/* ===== TABLA DE SIMBOLOS ===== */
#define MAX_SYMBOLS 256
#define MAX_NAME    64
#define MAX_SCOPE   64

typedef enum { CLASS_VAR, CLASS_FUNC, CLASS_CONST, CLASS_MACRO, CLASS_PARAM } SymClass;
typedef enum { TYPE_INT, TYPE_DOUBLE, TYPE_UNKNOWN } SymType;

typedef struct {
    char     name[MAX_NAME];
    SymClass cls;
    SymType  type;
    char     scope[MAX_SCOPE];
    int      arity;    /* -1 = variadic (like printf) */
    int      is_const;
} Symbol;

static Symbol sym_table[MAX_SYMBOLS];
static int    sym_count = 0;

static char    current_scope[MAX_SCOPE] = "global";
static SymType current_func_return_type = TYPE_UNKNOWN;

static int sem_errors = 0;
static int syn_errors = 0;
extern int lex_errors;

/* ===== CALL STACK para aridad y tipos ===== */
#define MAX_CALL_DEPTH 32
typedef struct {
    char name[MAX_NAME];
    int  arg_count;
    int  line;
} CallCtx;
static CallCtx call_stack[MAX_CALL_DEPTH];
static int     call_depth = 0;

/* ===== PROTOTIPOS ===== */
static Symbol     *sym_lookup(const char *name, const char *scope);
static Symbol     *sym_lookup_any(const char *name);
static Symbol     *sym_find_func(const char *name);
static Symbol     *sym_add(const char *name, SymClass cls, SymType type,
                            const char *scope, int arity, int is_const);
static const char *type_name(SymType t);
static const char *class_name(SymClass c);
static void        print_symbol_table(void);
static void        push_call(const char *fname, int line);
static void        check_arg(int arg_type, int arg_line);
static void        pop_and_check_arity(int close_line);

void yyerror(const char *msg);
%}

%union {
    int       ival;
    double    dval;
    char      sval[256];
    DefineVal define_val;
    int       type_tag;
}

/* ---- tokens ---- */
%token <sval>        INCLUDE ID STRING_LIT MAIN
%token <define_val>  DEFINE
%token <ival>        INT_LIT
%token <dval>        FLOAT_LIT
%token INT DOUBLE CONST RETURN IF ELSE WHILE FOR
%token PLUS MINUS TIMES DIV ASSIGN SEMICOLON COMMA
%token LPAREN RPAREN LBRACE RBRACE
%token EQ NEQ LT GT LE GE AND OR NOT

%type <type_tag> type expr
%type <sval>     id_tok

/* ---- precedencia ---- */
%right ASSIGN
%left  OR
%left  AND
%left  EQ NEQ
%left  LT GT LE GE
%left  PLUS MINUS
%left  TIMES DIV
%right NOT UMINUS

%nonassoc LOWER_THAN_ELSE
%nonassoc ELSE

%%

/* ===== PROGRAMA ===== */
program
    : preamble func_list main_func
        { print_symbol_table(); }
    | error
        {
            yyerrok;
            syn_errors++;
            fprintf(stderr, "Error sintactico en linea %d: estructura de programa invalida\n", yylineno);
        }
    ;

/* ===== PREAMBULO ===== */
preamble
    : /* empty */
    | preamble preambulo_item
    ;

preambulo_item
    : INCLUDE
        { /* libreria reconocida */ }
    | DEFINE
        {
            if (sym_lookup_any($1.name)) {
                fprintf(stderr, "Error semantico en linea %d: macro '%s' ya definida.\n",
                        $1.line, $1.name);
                sem_errors++;
            } else {
                SymType t = (strchr($1.value, '.') != NULL) ? TYPE_DOUBLE : TYPE_INT;
                sym_add($1.name, CLASS_MACRO, t, "global", 0, 1);
            }
        }
    | CONST type id_tok ASSIGN expr SEMICOLON
        {
            if (sym_lookup_any($3)) {
                fprintf(stderr, "Error semantico en linea %d: simbolo '%s' ya declarado.\n",
                        yylineno, $3);
                sem_errors++;
            } else {
                sym_add($3, CLASS_CONST, (SymType)$2, "global", 0, 1);
            }
        }
    | error SEMICOLON
        {
            yyerrok;
            syn_errors++;
            fprintf(stderr, "Error sintactico en linea %d: directiva invalida\n", yylineno);
        }
    ;

/* ===== LISTA DE FUNCIONES ===== */
func_list
    : /* empty */
    | func_list func_def
    ;

func_def
    : type id_tok
        {
            if (sym_lookup_any($2)) {
                fprintf(stderr, "Error semantico en linea %d: simbolo '%s' ya declarado.\n",
                        yylineno, $2);
                sem_errors++;
            } else {
                sym_add($2, CLASS_FUNC, (SymType)$1, "global", 0, 0);
            }
            strcpy(current_scope, $2);
            current_func_return_type = (SymType)$1;
        }
      LPAREN param_list RPAREN LBRACE stmt_list RBRACE
        {
            strcpy(current_scope, "global");
            current_func_return_type = TYPE_UNKNOWN;
        }
    | error RBRACE
        {
            yyerrok;
            syn_errors++;
            fprintf(stderr, "Error sintactico en linea %d: definicion de funcion invalida\n", yylineno);
        }
    ;

/* ===== PARAMETROS ===== */
param_list
    : /* empty */
    | params
    ;

params
    : param
    | params COMMA param
    ;

param
    : type id_tok
        {
            Symbol *f = sym_lookup_any(current_scope);
            if (f && f->cls == CLASS_FUNC) f->arity++;
            sym_add($2, CLASS_PARAM, (SymType)$1, current_scope, 0, 0);
        }
    ;

/* ===== FUNCION MAIN ===== */
main_func
    : INT MAIN LPAREN RPAREN
        {
            strcpy(current_scope, "main");
            current_func_return_type = TYPE_INT;
            if (!sym_lookup_any("main")) {
                sym_add("main", CLASS_FUNC, TYPE_INT, "global", 0, 0);
            }
        }
      LBRACE stmt_list RBRACE
        {
            strcpy(current_scope, "global");
            current_func_return_type = TYPE_UNKNOWN;
        }
    | error RBRACE
        {
            yyerrok;
            syn_errors++;
            fprintf(stderr, "Error sintactico en linea %d: definicion de main invalida\n", yylineno);
        }
    ;

/* ===== SENTENCIAS ===== */
stmt_list
    : /* empty */
    | stmt_list stmt
    ;

stmt
    : type id_tok ASSIGN expr SEMICOLON
        {
            if (sym_lookup($2, current_scope)) {
                fprintf(stderr, "Error semantico en linea %d: simbolo '%s' ya declarado.\n",
                        yylineno, $2);
                sem_errors++;
            } else {
                sym_add($2, CLASS_VAR, (SymType)$1, current_scope, 0, 0);
            }
        }
    | type id_tok SEMICOLON
        {
            if (sym_lookup($2, current_scope)) {
                fprintf(stderr, "Error semantico en linea %d: simbolo '%s' ya declarado.\n",
                        yylineno, $2);
                sem_errors++;
            } else {
                sym_add($2, CLASS_VAR, (SymType)$1, current_scope, 0, 0);
            }
        }
    | id_tok ASSIGN expr SEMICOLON
        {
            Symbol *s = sym_lookup_any($1);
            if (!s) {
                fprintf(stderr, "Error semantico en linea %d: variable '%s' no declarada en el ambito actual.\n",
                        yylineno, $1);
                sem_errors++;
            } else if (s->is_const) {
                fprintf(stderr, "Error semantico en linea %d: no se puede asignar un valor a la constante '%s'.\n",
                        yylineno, $1);
                sem_errors++;
            }
        }
    | RETURN expr SEMICOLON
        {
            if (current_func_return_type == TYPE_INT && $2 == TYPE_DOUBLE) {
                fprintf(stderr, "Error semantico en linea %d: tipo de retorno incompatible (se esperaba int, se recibio double).\n",
                        yylineno);
                sem_errors++;
            }
        }
    | id_tok LPAREN { push_call($<sval>1, yylineno); } expr_arg_list_s RPAREN SEMICOLON
        { pop_and_check_arity(yylineno); }
    | if_stmt
    | while_stmt
    | error SEMICOLON
        {
            yyerrok;
            syn_errors++;
            fprintf(stderr, "Error sintactico en linea %d: sentencia invalida\n", yylineno);
        }
    ;

/* arg list for call statements */
expr_arg_list_s
    : /* empty */
    | expr_items_s
    ;

expr_items_s
    : expr                      { check_arg($1, yylineno); }
    | expr_items_s COMMA expr   { check_arg($3, yylineno); }
    ;

/* ===== IF ===== */
if_stmt
    : IF LPAREN cond_expr RPAREN LBRACE stmt_list RBRACE %prec LOWER_THAN_ELSE
    | IF LPAREN cond_expr RPAREN LBRACE stmt_list RBRACE ELSE LBRACE stmt_list RBRACE
    ;

/* ===== WHILE ===== */
while_stmt
    : WHILE LPAREN cond_expr RPAREN LBRACE stmt_list RBRACE
    ;

/* ===== CONDICION ===== */
cond_expr
    : cond_expr AND cond_expr
    | cond_expr OR  cond_expr
    | NOT cond_expr
    | expr relop expr
    | expr
    ;

relop : EQ | NEQ | LT | GT | LE | GE ;

/* ===== EXPRESIONES ===== */
expr
    : expr PLUS  expr
        { $$ = ($1 == TYPE_DOUBLE || $3 == TYPE_DOUBLE) ? TYPE_DOUBLE : TYPE_INT; }
    | expr MINUS expr
        { $$ = ($1 == TYPE_DOUBLE || $3 == TYPE_DOUBLE) ? TYPE_DOUBLE : TYPE_INT; }
    | expr TIMES expr
        { $$ = ($1 == TYPE_DOUBLE || $3 == TYPE_DOUBLE) ? TYPE_DOUBLE : TYPE_INT; }
    | expr DIV expr
        { $$ = TYPE_DOUBLE; }
    | MINUS expr %prec UMINUS
        { $$ = $2; }
    | INT_LIT
        { $$ = TYPE_INT; }
    | FLOAT_LIT
        { $$ = TYPE_DOUBLE; }
    | STRING_LIT
        { $$ = TYPE_UNKNOWN; }
    | id_tok
        {
            Symbol *s = sym_lookup_any($1);
            if (!s) {
                fprintf(stderr, "Error semantico en linea %d: variable '%s' no declarada en el ambito actual.\n",
                        yylineno, $1);
                sem_errors++;
                $$ = TYPE_UNKNOWN;
            } else {
                $$ = s->type;
            }
        }
    | id_tok LPAREN { push_call($<sval>1, yylineno); } expr_arg_list RPAREN
        {
            pop_and_check_arity(yylineno);
            Symbol *f = sym_find_func($1);
            $$ = (f ? f->type : TYPE_UNKNOWN);
        }
    ;

/* arg list for call expressions */
expr_arg_list
    : /* empty */
    | expr_items
    ;

expr_items
    : expr                      { check_arg($1, yylineno); }
    | expr_items COMMA expr     { check_arg($3, yylineno); }
    ;

/* ===== TIPOS ===== */
type
    : INT    { $$ = TYPE_INT; }
    | DOUBLE { $$ = TYPE_DOUBLE; }
    ;

/* ===== ID TOKEN ===== */
id_tok
    : ID { strcpy($$, $1); }
    ;

%%

/* ===== IMPLEMENTACION: TABLA DE SIMBOLOS ===== */

static Symbol *sym_lookup(const char *name, const char *scope) {
    for (int i = 0; i < sym_count; i++) {
        if (strcmp(sym_table[i].name, name) == 0 &&
            strcmp(sym_table[i].scope, scope) == 0)
            return &sym_table[i];
    }
    return NULL;
}

static Symbol *sym_lookup_any(const char *name) {
    for (int i = 0; i < sym_count; i++) {
        if (strcmp(sym_table[i].name, name) == 0 &&
            strcmp(sym_table[i].scope, current_scope) == 0)
            return &sym_table[i];
    }
    for (int i = 0; i < sym_count; i++) {
        if (strcmp(sym_table[i].name, name) == 0 &&
            strcmp(sym_table[i].scope, "global") == 0)
            return &sym_table[i];
    }
    return NULL;
}

static Symbol *sym_find_func(const char *name) {
    for (int i = 0; i < sym_count; i++) {
        if (strcmp(sym_table[i].name, name) == 0 &&
            (sym_table[i].cls == CLASS_FUNC))
            return &sym_table[i];
    }
    return NULL;
}

static Symbol *sym_add(const char *name, SymClass cls, SymType type,
                        const char *scope, int arity, int is_const) {
    if (sym_count >= MAX_SYMBOLS) {
        fprintf(stderr, "Error interno: tabla de simbolos llena\n");
        return NULL;
    }
    Symbol *s = &sym_table[sym_count++];
    strncpy(s->name,  name,  MAX_NAME-1);  s->name[MAX_NAME-1]  = '\0';
    strncpy(s->scope, scope, MAX_SCOPE-1); s->scope[MAX_SCOPE-1] = '\0';
    s->cls      = cls;
    s->type     = type;
    s->arity    = arity;
    s->is_const = is_const;
    return s;
}

static const char *type_name(SymType t) {
    switch (t) {
        case TYPE_INT:    return "int";
        case TYPE_DOUBLE: return "double";
        default:          return "unknown";
    }
}

static const char *class_name(SymClass c) {
    switch (c) {
        case CLASS_VAR:   return "variable";
        case CLASS_FUNC:  return "funcion";
        case CLASS_CONST: return "constante";
        case CLASS_MACRO: return "macro";
        case CLASS_PARAM: return "parametro";
        default:          return "?";
    }
}

/* ===== CALL STACK ===== */

static void push_call(const char *fname, int line) {
    if (call_depth < MAX_CALL_DEPTH) {
        strncpy(call_stack[call_depth].name, fname, MAX_NAME-1);
        call_stack[call_depth].name[MAX_NAME-1] = '\0';
        call_stack[call_depth].arg_count = 0;
        call_stack[call_depth].line      = line;
        call_depth++;
    }
}

static void check_arg(int arg_type, int arg_line) {
    if (call_depth <= 0) return;
    CallCtx *ctx = &call_stack[call_depth - 1];
    int arg_index = ctx->arg_count;
    ctx->arg_count++;

    /* find the arg_index-th parameter of the function */
    int found = 0, param_idx = 0;
    for (int i = 0; i < sym_count; i++) {
        if (sym_table[i].cls == CLASS_PARAM &&
            strcmp(sym_table[i].scope, ctx->name) == 0) {
            if (param_idx == arg_index) {
                found = 1;
                if (sym_table[i].type == TYPE_INT && arg_type == TYPE_DOUBLE) {
                    fprintf(stderr,
                        "Error semantico en linea %d: tipo incompatible en argumento %d de '%s'"
                        " (se esperaba 'int', se recibio 'double').\n",
                        ctx->line, arg_index + 1, ctx->name);
                    sem_errors++;
                }
                break;
            }
            param_idx++;
        }
    }
    (void)found;
    (void)arg_line;
}

static void pop_and_check_arity(int close_line) {
    if (call_depth <= 0) return;
    call_depth--;
    CallCtx *ctx = &call_stack[call_depth];
    Symbol  *f   = sym_find_func(ctx->name);
    if (f && f->arity >= 0 && f->arity != ctx->arg_count) {
        fprintf(stderr,
            "Error semantico en linea %d: la funcion '%s' espera %d argumento(s), pero recibio %d.\n",
            ctx->line, ctx->name, f->arity, ctx->arg_count);
        sem_errors++;
    }
    (void)close_line;
}

/* ===== TABLA DE SIMBOLOS - impresion ===== */

static void print_symbol_table(void) {
    printf("\n========== TABLA DE SIMBOLOS ==========\n");
    printf("%-20s %-12s %-8s %-12s %-8s %-8s\n",
           "Nombre", "Clase", "Tipo", "Ambito", "Aridad", "Const");
    printf("%-20s %-12s %-8s %-12s %-8s %-8s\n",
           "--------------------","------------","--------",
           "------------","--------","--------");
    for (int i = 0; i < sym_count; i++) {
        Symbol *s = &sym_table[i];
        if (s->cls == CLASS_FUNC && s->arity == -1) continue; /* skip built-ins */
        printf("%-20s %-12s %-8s %-12s %-8d %-8s\n",
               s->name,
               class_name(s->cls),
               type_name(s->type),
               s->scope,
               s->arity,
               s->is_const ? "si" : "no");
    }
    printf("=======================================\n\n");
    printf("--- Resumen de errores ---\n");
    printf("  Errores lexicos:     %d\n", lex_errors);
    printf("  Errores sintacticos: %d\n", syn_errors);
    printf("  Errores semanticos:  %d\n", sem_errors);
    printf("--------------------------\n");
    int total = lex_errors + syn_errors + sem_errors;
    if (total == 0)
        printf("ACCEPT\n");
    else
        printf("REJECT (total errores: %d)\n", total);
}

void yyerror(const char *msg) {
    fprintf(stderr, "Error sintactico en linea %d: %s\n", yylineno, msg);
    syn_errors++;
}

int main(int argc, char *argv[]) {
    /* built-in functions (arity=-1 = variadic) */
    sym_add("printf", CLASS_FUNC, TYPE_INT, "global", -1, 0);
    sym_add("scanf",  CLASS_FUNC, TYPE_INT, "global", -1, 0);

    if (argc > 1) {
        FILE *f = fopen(argv[1], "r");
        if (!f) { perror(argv[1]); return 1; }
        yyin = f;
    }
    yyparse();
    return 0;
}
