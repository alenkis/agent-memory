//! Stateless, versioned JSON adapter for the verified native memory core.

pub mod wire;

use agent_memory as core;
use serde::Deserialize;
use wire::{
    Operation, OperationResult, PROTOCOL_VERSION, ProtocolError, RecallQuery, Request, Response,
    Snapshot,
};

/// Read only the version on the first pass. This permits a stable version error
/// even when a future request uses a different schema. The second pass checks
/// the full v1 schema, including duplicate and unknown fields.
#[derive(Deserialize)]
struct VersionHeader {
    protocol_version: u32,
}

fn decode_error(error: serde_json::Error) -> ProtocolError {
    let line = error.line();
    let column = error.column();
    let message = error.to_string();
    if error.is_syntax() || error.is_eof() {
        ProtocolError::InvalidJson {
            message,
            line,
            column,
        }
    } else {
        ProtocolError::InvalidRequest {
            message,
            line,
            column,
        }
    }
}

fn check_version(version: u32) -> Result<(), ProtocolError> {
    if version == PROTOCOL_VERSION {
        Ok(())
    } else {
        Err(ProtocolError::UnsupportedProtocolVersion {
            received: version,
            supported: PROTOCOL_VERSION,
        })
    }
}

fn envelope(result: Result<OperationResult, ProtocolError>) -> Response {
    match result {
        Ok(result) => Response::Ok {
            protocol_version: PROTOCOL_VERSION,
            result,
        },
        Err(error) => Response::Error {
            protocol_version: PROTOCOL_VERSION,
            error,
        },
    }
}

/// Parse and execute exactly one request, returning a versioned result or error.
pub fn handle_json(input: &[u8]) -> Response {
    let result = (|| {
        if let Err(error) = std::str::from_utf8(input) {
            let offset = error.valid_up_to();
            let prefix = &input[..offset];
            let line = 1 + prefix.iter().filter(|byte| **byte == b'\n').count();
            let column = offset
                - prefix
                    .iter()
                    .rposition(|byte| *byte == b'\n')
                    .map_or(0, |i| i + 1)
                + 1;
            return Err(ProtocolError::InvalidJson {
                message: error.to_string(),
                line,
                column,
            });
        }
        // Validate the entire JSON syntax before inspecting the envelope. In
        // particular, a malformed trailing field remains a syntax error even if
        // an earlier version field has the wrong type.
        serde_json::from_slice::<serde::de::IgnoredAny>(input).map_err(decode_error)?;
        let header: VersionHeader = serde_json::from_slice(input).map_err(decode_error)?;
        check_version(header.protocol_version)?;
        let request: Request = serde_json::from_slice(input).map_err(decode_error)?;
        execute(request)
    })();
    envelope(result)
}

/// Execute already decoded wire types through the native API.
pub fn handle(request: Request) -> Response {
    envelope(execute(request))
}

fn execute(request: Request) -> Result<OperationResult, ProtocolError> {
    check_version(request.protocol_version)?;
    let evidence = request.evidence.into_iter().map(Into::into).collect();
    let state = core::validate_snapshot(
        request.state.into(),
        request.expected_scope,
        &evidence,
        request.capacity as usize,
    )
    .map_err(|cause| ProtocolError::InvalidSnapshot {
        cause: cause.into(),
    })?;

    fn snapshot(state: core::ValidatedState) -> OperationResult {
        OperationResult::Snapshot {
            state: Snapshot::from(state.into_snapshot()),
        }
    }

    match request.operation {
        Operation::Validate {} => Ok(snapshot(state)),
        Operation::Remember { changes } => {
            let changes = changes.into_iter().map(Into::into).collect();
            Ok(snapshot(core::remember(state, &changes, &evidence)?))
        }
        Operation::Forget { keys } => {
            let changes = keys
                .into_iter()
                .map(|key| core::MemoryChange::Forget(key.into()))
                .collect();
            Ok(snapshot(core::apply(state, &changes, &evidence)?))
        }
        Operation::Recall { query } => {
            let entries = match query {
                RecallQuery::Exact { key } => core::recall(&state, key.into())
                    .into_iter()
                    .cloned()
                    .map(Into::into)
                    .collect(),
                RecallQuery::Filter { filter } => core::recall_filtered(&state, filter.into())
                    .into_iter()
                    .cloned()
                    .map(Into::into)
                    .collect(),
            };
            Ok(OperationResult::Recall { entries })
        }
        Operation::Infer {
            query,
            rules,
            effort_limit,
        } => {
            let rules = rules.into_iter().map(Into::into).collect();
            let outcome = core::infer(&state, &rules, query.into(), effort_limit as usize)
                .map_err(|cause| ProtocolError::Inference {
                    cause: cause.into(),
                })?;
            Ok(OperationResult::Infer {
                outcome: outcome.into(),
            })
        }
        Operation::CheckWitness {
            query,
            rules,
            witness,
        } => {
            let rules = rules.into_iter().map(Into::into).collect();
            Ok(OperationResult::WitnessCheck {
                accepted: core::check_witness(&state, &rules, query.into(), &witness.into()),
            })
        }
    }
}
