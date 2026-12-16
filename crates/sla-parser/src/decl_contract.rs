//! contract-attr 55859 (S1): requires/ensures attribute
//! parsing, split out of decl.rs for the 700-line file cap.
//! Parsing only; predicate subset legality is checker S2.

use sla_ast::node::Node;
use sla_lexer::Tag;

use crate::decl::DeclMods;
use crate::error::{ParseError, ParseErrorKind};
use crate::parser::Parser;

impl<'a> Parser<'a> {
    /// contract-attr 55859 (S1): `@requires(<pred>)` /
    /// `@ensures(<pred>)`, optionally `@requires(runtime, <pred>)`,
    /// stacked before a `fn` (multiple attributes conjoin). The
    /// first attribute's name and `@` line are already consumed by
    /// `parse_at_decl`; further stacked attributes are consumed
    /// here. A stacked `@arena` is honoured as well. The predicate
    /// is parsed with the ordinary expression parser and stored
    /// verbatim — subset legality is checker S2.
    pub fn parse_contract_attr_decl(
        &mut self,
        first_is_ensures: bool,
        first_line: u32,
    ) -> Result<Node, ParseError> {
        let mut contracts = Vec::new();
        let mut is_ensures = first_is_ensures;
        let mut line = first_line;
        loop {
            self.expect(Tag::LParen)?;
            // `runtime` is the tier marker only when a comma
            // follows it; `@requires(runtime < 3)` keeps `runtime`
            // as an ordinary predicate name.
            let is_runtime = self.peek() == Tag::Identifier
                && self.cur_text() == "runtime"
                && self.peek2() == Tag::Comma;
            if is_runtime {
                self.advance();
                self.expect(Tag::Comma)?;
            }
            let predicate = self.parse_expr(0)?;
            self.expect(Tag::RParen)?;
            contracts.push(sla_ast::decls::ContractAttr {
                kind: if is_ensures {
                    sla_ast::decls::ContractKind::Ensures
                } else {
                    sla_ast::decls::ContractKind::Requires
                },
                is_runtime,
                predicate: Box::new(predicate),
                line,
            });
            // Another stacked contract attribute?
            if self.peek() == Tag::At
                && self.peek2() == Tag::Identifier
                && matches!(self.peek2_text(), "requires" | "ensures")
            {
                line = self.cur_line();
                self.expect(Tag::At)?;
                is_ensures = self.expect_identifier()? == "ensures";
                continue;
            }
            break;
        }
        let mut is_arena = false;
        if self.peek() == Tag::At
            && self.peek2() == Tag::Identifier
            && self.peek2_text() == "arena"
        {
            self.expect(Tag::At)?;
            self.expect_identifier()?;
            is_arena = true;
        }
        let mut mods = DeclMods::default();
        mods.is_pub = self.eat(Tag::KeywordPub);
        mods.is_inline = self.eat(Tag::KeywordInline);
        mods.is_async = self.eat(Tag::KeywordAsync);
        if self.peek() != Tag::KeywordFn {
            return Err(self.err_here(ParseErrorKind::ExpectedDeclaration));
        }
        self.advance();
        let mut node = self.parse_func_decl_rest(&mods, false)?;
        if let Node::FuncDecl(f) = &mut node {
            f.contracts = contracts;
            f.is_arena = is_arena;
        }
        Ok(node)
    }

}
