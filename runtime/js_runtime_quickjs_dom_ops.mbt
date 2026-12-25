///|
/// QuickJS runtime DOM operation parsing and application
///
/// Converts the domOps emitted by the JavaScript mock DOM into DomTree
/// mutations.

///|
/// DOM operation type
priv struct DomOp {
  op : String
  id : Int32
  parent_id : Int32
  child_id : Int32
  ref_id : Int32 // Reference node ID for insertBefore
  tag_name : String
  text : String
  name : String
  value : String
  has_name : Bool
  has_value : Bool
  delegates_focus : Bool
  slot_assignment : String
  clonable : Bool
  serializable : Bool
}

///|
/// What the JS side returns for one run: { success, value, logs, domOps, error? }.
///
/// It is read as an object, never as JSON text: page content ends up in it, and
/// text such as a lone "{" must not be able to disturb how it is read.
#external
priv type JsRunResult

///|
extern "js" fn JsRunResult::success(self : JsRunResult) -> Bool =
  #| (result) => result.success === true

///|
/// A string field, or "" when it is absent or not a string
extern "js" fn JsRunResult::string(self : JsRunResult, name : String) -> String =
  #| (result, name) => typeof result[name] === 'string' ? result[name] : ''

///|
extern "js" fn JsRunResult::logs(self : JsRunResult) -> FixedArray[String] =
  #| (result) => Array.from(result.logs || []).filter((log) => typeof log === 'string')

///|
extern "js" fn JsRunResult::dom_op_count(self : JsRunResult) -> Int32 =
  #| (result) => result.domOps ? result.domOps.length : 0

///|
extern "js" fn JsRunResult::dom_op(
  self : JsRunResult,
  index : Int32,
) -> JsDomOp =
  #| (result, index) => result.domOps[index]

///|
/// One entry of `domOps`. Fields that an operation does not use are absent.
#external
priv type JsDomOp

///|
extern "js" fn JsDomOp::string(self : JsDomOp, name : String) -> String =
  #| (op, name) => typeof op[name] === 'string' ? op[name] : ''

///|
extern "js" fn JsDomOp::int(self : JsDomOp, name : String) -> Int32 =
  #| (op, name) => typeof op[name] === 'number' ? op[name] | 0 : 0

///|
extern "js" fn JsDomOp::bool(self : JsDomOp, name : String) -> Bool =
  #| (op, name) => op[name] === true

///|
/// Read a run result and its DOM operations
fn read_run_result(run : JsRunResult) -> (JsResult, Array[DomOp]) {
  let success = run.success()
  let value = run.string(if success { "value" } else { "error" })
  let ops : Array[DomOp] = []
  for i in 0..<run.dom_op_count() {
    ops.push(read_dom_op(run.dom_op(i)))
  }
  ({ value, logs: Array::from_fixed_array(run.logs()), success, }, ops)
}

///|
fn read_dom_op(op : JsDomOp) -> DomOp {
  {
    op: op.string("op"),
    id: op.int("id"),
    parent_id: op.int("parentId"),
    child_id: op.int("childId"),
    ref_id: op.int("refId"),
    tag_name: op.string("tagName"),
    text: op.string("text"),
    name: op.string("name"),
    value: op.string("value"),
    has_name: op.bool("hasName"),
    has_value: op.bool("hasValue"),
    delegates_focus: op.bool("delegatesFocus"),
    slot_assignment: op.string("slotAssignment"),
    clonable: op.bool("clonable"),
    serializable: op.bool("serializable"),
  }
}

///|
fn parse_custom_states_value(value : String) -> Array[String] {
  let states : Array[String] = []
  if value.is_empty() {
    return states
  }
  for part in value.split(" ") {
    let state = part.trim().to_owned()
    if !state.is_empty() {
      states.push(state)
    }
  }
  states
}

///|
/// Resolve ID to NodeId for apply_dom_ops
/// If ID is in map, use mapped value; otherwise treat as direct DomTree NodeId
fn resolve_dom_id(id_map : Map[Int32, @dom.NodeId], id : Int32) -> @dom.NodeId? {
  match id_map.get(id) {
    Some(node_id) => Some(node_id)
    None =>
      // ID might be a direct DomTree NodeId (from DOM initialization)
      if id > 0 {
        Some(@dom.NodeId::from_int(id))
      } else {
        None
      }
  }
}

///|
/// Apply DOM operations to DomTree
fn apply_dom_ops(dom : @dom.DomTree, ops : Array[DomOp]) -> Unit {
  // Map mock IDs to real NodeIds
  let id_map : Map[Int32, @dom.NodeId] = Map([])

  // Pre-populate with body (id=2 in mock)
  match dom.query_selector(dom.get_document(), "body") {
    Ok(Some(body_id)) => id_map.set(2, body_id)
    _ => ()
  }
  // Pre-populate with html (id=1 in mock)
  match dom.query_selector(dom.get_document(), "html") {
    Ok(Some(html_id)) => id_map.set(1, html_id)
    _ => ()
  }
  for op in ops {
    match op.op {
      "createElement" =>
        match
          dom.create_runtime_node(op.id, @dom.Element, tag_name=op.tag_name) {
          Ok(node_id) => id_map.set(op.id, node_id)
          Err(_) => ()
        }
      "createTextNode" =>
        match dom.create_runtime_node(op.id, @dom.Text, text_content=op.text) {
          Ok(node_id) => id_map.set(op.id, node_id)
          Err(_) => ()
        }
      "createComment" =>
        match
          dom.create_runtime_node(op.id, @dom.Comment, text_content=op.text) {
          Ok(node_id) => id_map.set(op.id, node_id)
          Err(_) => ()
        }
      "createDocumentFragment" =>
        match dom.create_runtime_node(op.id, @dom.DocumentFragment) {
          Ok(node_id) => id_map.set(op.id, node_id)
          Err(_) => ()
        }
      "attachShadow" =>
        match
          (
            resolve_dom_id(id_map, op.parent_id),
            resolve_dom_id(id_map, op.child_id),
          ) {
          (Some(host), Some(shadow_root)) => {
            let init = @dom.ShadowRootInit::new(
              mode=op.value,
              delegates_focus=op.delegates_focus,
              slot_assignment=if op.slot_assignment.length() > 0 {
                op.slot_assignment
              } else {
                "named"
              },
              clonable=op.clonable,
              serializable=op.serializable,
            )
            let _ = dom.attach_existing_shadow_root_with_init(
              host, shadow_root, init,
            )
          }
          _ => ()
        }
      "appendChild" =>
        match
          (
            resolve_dom_id(id_map, op.parent_id),
            resolve_dom_id(id_map, op.child_id),
          ) {
          (Some(parent), Some(child)) => {
            let _ = dom.append_child(parent, child)
          }
          _ => ()
        }
      "insertBefore" =>
        match
          (
            resolve_dom_id(id_map, op.parent_id),
            resolve_dom_id(id_map, op.child_id),
          ) {
          (Some(parent), Some(child)) => {
            let ref_node = if op.ref_id > 0 {
              resolve_dom_id(id_map, op.ref_id)
            } else {
              None
            }
            let _ = dom.insert_before(parent, child, ref_node)
          }
          _ => ()
        }
      "replaceChild" => {
        let parent_id = resolve_dom_id(id_map, op.parent_id)
        let new_child_id = resolve_dom_id(id_map, op.child_id)
        let old_child_id = resolve_dom_id(id_map, op.ref_id)
        match (parent_id, new_child_id, old_child_id) {
          (Some(parent), Some(new_child), Some(old_child)) => {
            // replaceChild: insert new before old, then remove old
            let _ = dom.insert_before(parent, new_child, Some(old_child))
            let _ = dom.remove_child(parent, old_child)
          }
          _ => ()
        }
      }
      "removeChild" =>
        match
          (
            resolve_dom_id(id_map, op.parent_id),
            resolve_dom_id(id_map, op.child_id),
          ) {
          (Some(parent), Some(child)) => {
            let _ = dom.remove_child(parent, child)
          }
          _ => ()
        }
      "setAttribute" =>
        match resolve_dom_id(id_map, op.id) {
          Some(node_id) => {
            let _ = dom.set_attribute(node_id, op.name, op.value)
          }
          None => ()
        }
      "removeAttribute" =>
        match resolve_dom_id(id_map, op.id) {
          Some(node_id) => {
            let _ = dom.remove_attribute(node_id, op.name)
          }
          None => ()
        }
      "setCustomStates" =>
        match resolve_dom_id(id_map, op.id) {
          Some(node_id) => {
            let _ = dom.set_custom_states(
              node_id,
              parse_custom_states_value(op.value),
            )
          }
          None => ()
        }
      "setFormValue" =>
        match resolve_dom_id(id_map, op.id) {
          Some(node_id) => {
            let form_value = if op.has_name { Some(op.name) } else { None }
            let form_state_value = if op.has_value {
              Some(op.value)
            } else {
              None
            }
            let _ = dom.set_form_associated_state(
              node_id, form_value, form_state_value,
            )
          }
          None => ()
        }
      "setTextContent" =>
        match resolve_dom_id(id_map, op.id) {
          Some(node_id) => {
            let _ = dom.set_text_content(node_id, op.value)
          }
          None => ()
        }
      _ => ()
    }
  }
}
