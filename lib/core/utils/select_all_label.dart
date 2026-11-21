/// The select bars' Select all button (Home's top bar, the Transcript tab's
/// line select bar): "Deselect all" once every one of [total] is picked,
/// since a tap then clears the picks. One source so the bars can't drift
/// (QA T13).
String selectAllLabel({required int picked, required int total}) =>
    total > 0 && picked >= total ? 'Deselect all' : 'Select all';
