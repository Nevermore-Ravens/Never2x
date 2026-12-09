package funkin.core.accuracy;

/*inline auto
wife2(float maxms, float ts) -> float
{
	maxms = maxms * 1000.F;
	float avedeviation = 95.F * ts;
	float y = 1 - static_cast<float>(
					pow(2, -1 * maxms * maxms / (avedeviation * avedeviation)));
	y = static_cast<float>(pow(y, 2));
	return (2 - -8) * (1 - y) + -8;
}
*/

// not exactly sure how wife2 worked so
// i kinda had to throw shit together from wife3 and hope for the best
class Wife2 extends AccuracyHandler {
	var notesPlayed:Float = 0.0;
	var notesHit:Int = 0;
	public function new() {
		super('Wife2');
	}

	var _current:Float = 0.0;

	public static final mineHitWeight:Float = -7.0;
	public static final holdDropWeight:Float = -4.5;
	public static final missWeight:Float = -5.0;

	function calculate(maxms:Float):Float {
		var ts:Float = switch HitWindows.type {
			default: 1; // etterna limits judge scaling to j4 because        IDK

			case STEPMANIA_J5: 0.84;
			case STEPMANIA_J6: 0.66;
			case STEPMANIA_J7: 0.5;
			case STEPMANIA_J8: 0.33;
			case STEPMANIA_JUSTICE: 0.2;
		}

		var avedeviation:Float = 95 * ts;
		var y:Float = 1 - (Math.pow(2, -1 * maxms * maxms / (avedeviation * avedeviation)));
		y = Math.pow(y, 2);
		return (2 - -8) * (1 - y) + -8;
	}

	override function noteHit(note:Note, ?deviation:Float) {
		deviation ??= note.getDeviation();

		if (note.behavior.punishable) {
			notesPlayed += mineHitWeight;
		} else {
			notesPlayed += calculate(deviation);
			notesHit += 2;
		}
	}

	override function noteMissed(_) {
		notesPlayed += missWeight;
		notesHit += 2;
	}

	override function sustainDropped(_) {
		notesPlayed += holdDropWeight;
	}

	override function get(_):Float {
		if (notesPlayed <= 0.0) return 0.0;
		return (notesPlayed / notesHit) * 100;
	}
}