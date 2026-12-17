//! contract-attr 55859 (S1): requires/ensures attribute
//! parsing, split out of decl.rs for the 700-line file cap.
//! Parsing only; predicate subset legality is checker S2.
//!
//! region-p3 58457 (S1): `@region(...)` stacks in the same
//! loop (design §2.1). Items are `name` / `name.*` parameter
//! ties; clause legality (SLA-REGION-001/002/005) is the
//! checker's S1 gate, not the parser's. At most one `@region`
//! per function — a second one is a loud parse error, never a
//! silent merge.

use sla_ast::node::Node;
use sla_lexer::Tag;

use crate::decl::DeclMods;
use crate::error::{ParseError, ParseErrorKind};
use crate::parser::Parser;

/// Which stacked attribute `parse_at_decl` just consumed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContractAttrHead {
    Requires,
    Ensures,
    Region,
}

impl<'a> Parser<'a> {
    /// contract-attr 55859 (S1): `@requires(<pred>)` /
    /// `@ensures(<pred>)`, optionally `@requires(runtime, <pred>)`,
    /// stacked before a `fn` (multiple attributes conjoin). The
    /// first attribute's name and `@` line are already consumed by
    /// `parse_at_decl`; further stacked attributes are consumed
    /// here. A stacked `@arena` is honoured as well. The predicate
    /// is parsed with the ordinary expression parser and stored
    /// verbatim — subset legality is checker S2.
    ///
    /// region-p3 58457 (S1): `@region(<item>, ...)` joins the
    /// stacking set; an item is `name` or `name.*`, and the
    /// empty list `@region()` is legal syntax (static-only
    /// tie, judged by the checker).
    pub fn parse_contract_attr_decl(
        &mut self,
        first: ContractAttrHead,
        first_line: u32,
    ) -> Result<Node, ParseError> {
        let mut contracts = Vec::new();
        let mut region: Option<sla_ast::decls::RegionClause> = None;
        let mut head = first;
        let mut line = first_line;
        loop {
            match head {
                ContractAttrHead::Region => {
                    if region.is_some() {
                        return Err(self.err_here(ParseErrorKind::SyntaxError));
                    }
                    region = Some(self.parse_region_clause(line)?);
                }
                ContractAttrHead::Requires | ContractAttrHead::Ensures => {
                    let is_ensures = head == ContractAttrHead::Ensures;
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
                }
            }
            // Another stacked contract/region attribute?
            if self.peek() == Tag::At
                && self.peek2() == Tag::Identifier
                && matches!(self.peek2_text(), "requires" | "ensures" | "region")
            {
                line = self.cur_line();
                self.expect(Tag::At)?;
                head = match self.expect_identifier()?.as_str() {
                    "ensures" => ContractAttrHead::Ensures,
                    "region" => ContractAttrHead::Region,
                    _ => ContractAttrHead::Requires,
                };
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
            f.region = region;
            f.is_arena = is_arena;
        }
        Ok(node)
    }

    /// region-p3 58457 (S1): `@region()` / `@region(a, b.*)`.
    /// The `@region` name is already consumed; `line` is the
    /// `@` line (the clause's contract anchor).
    fn parse_region_clause(
        &mut self,
        line: u32,
    ) -> Result<sla_ast::decls::RegionClause, ParseError> {
        self.expect(Tag::LParen)?;
        let mut items = Vec::new();
        if !self.eat(Tag::RParen) {
            loop {
                let param = self.expect_identifier()?;
                let deref = if self.eat(Tag::Dot) {
                    self.expect(Tag::Asterisk)?;
                    true
                } else {
                    false
                };
                items.push(sla_ast::decls::RegionItem { param, deref });
                if self.eat(Tag::Comma) {
                    // A trailing comma before `)` is accepted.
                    if self.eat(Tag::RParen) {
                        break;
                    }
                    continue;
                }
                self.expect(Tag::RParen)?;
                break;
            }
        }
        Ok(sla_ast::decls::RegionClause { items, line })
    }
}
