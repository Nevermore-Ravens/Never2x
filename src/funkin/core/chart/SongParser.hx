package funkin.core.chart;

import sys.FileSystem;
import sys.io.File;
import haxe.io.Path;
import haxe.Json;
import nevermore.Nevermore;
import nevermore.core.Assets;
import nevermore.core.Chart;
import nevermore.core.ChartParser;
import moonchart.backend.FormatData;
import moonchart.formats.*;
import moonchart.formats.fnf.*;
import moonchart.formats.fnf.legacy.*;
import moonchart.formats.BasicFormat;
import funkin.core.Addons;

// simple FormatDetector.instanceFromFiles() won't work here
// because any simfile/osu files will just default to the first strumline
// the only way as of right now to go around this is to parse the file and
// then convert it to fnf, and then back to the universal format
// then any files will default to the player's strumline
// because we don't normally have access to mustHitSection
// also side-note
// notice how v-slice takes up like a third of this entire class
//
// this is fucking stupid but whatever
class SongParser extends ChartParser {
	static var extensions:Array<String> = ['json', 'sm', 'ssc', 'osu', 'qua', 'chart'];

	override function exists(path:String):Bool {
		return findInFolder(path) != ""; // returns an empty string if it screwed up
	}

	override function load(path:String, ?_):Chart {
		var result:Chart = Chart.dummyData();
		var file:String = findInFolder(path);

		if (file == "") return result;
		var path:Path = new Path(file);

		var fnf:FNFTroll = new FNFTroll();
		fnf.noteTypeResolver.register('Fake', BasicNoteType.FAKE);
		fnf.noteTypeResolver.register('Mine', BasicNoteType.MINE);
		fnf.bakedOffset = false;
		fnf.offsetHolds = false;

		// we need to add the bpm changes from the original format directly
		// as fnf limits bpm changes to per-section, rather than being specific
		function addBPMChanges(meta:BasicMetaData) {
			for (bpm in meta.bpmChanges) {
				result.timingPoints.push({
					time: bpm.time,
					tempo: bpm.bpm,
					beatsPerMeasure: Std.int(bpm.beatsPerMeasure)
				});
			}
		}

		inline function addEvents(format:DynamicFormat) {
			for (ev in format.getEvents()) {
				var event = EventInterp.interpEvent(ev, result, format);
				if (event != null)
					result.events.push(event);
			}
		}

		switch path.ext {
			case 'chart':
				var gh = new GuitarHero().fromFile(file);
				var meta:BasicMetaData = gh.getChartMeta();
				addBPMChanges(meta);
				addEvents(gh);
				result.offset = meta.offset;

				fnf.fromFormat(gh);

				// some gh charts can be 4k/6k but
				// for the sake of simplicity
				// im doing 5k
				fnf.data.song.keyCount = 5;
			
			case 'json':
				// parse the file ourselves
				// because we need to check if it's v-slice or legacy
				var json = Json.parse(File.getContent(file));
				
				// legacy
				if (json.song != null) {
					fnf.data = cast json;
					fnf.data.song.events ??= [];
					addBPMChanges(fnf.getChartMeta());
					addEvents(fnf);

				} else if (json.codenameChart != null) {
					var meta = Json.parse(File.getContent(path.dir + '/codename-meta.json'));
					var codename = new FNFCodename(cast json, cast meta);

					fnf.fromFormat(codename);
					addBPMChanges(codename.getChartMeta());
					addEvents(codename);

				// v-slice/0.3.0+
				// fucking kill me dude this format sucks dick
				} else {
					var meta = Json.parse(File.getContent(path.dir + '/vslice-meta.json'));
					var vslice = new FNFVSlice(cast json, cast meta);
					vslice.diffs = [Util.format(path.file)];

					fnf.fromFormat(vslice);
					addBPMChanges(vslice.getChartMeta());
					addEvents(vslice);
				}

			case 'sm':
				var sm:StepMania = new StepMania().fromFile(file);
				var meta:BasicMetaData = sm.getChartMeta();
				addBPMChanges(meta);
				addEvents(sm);
				result.offset = meta.offset;

				fnf.fromFormat(sm);

			case 'ssc':
				var ssc:CustomSSC = cast new CustomSSC().fromFile(file);
				var meta:BasicMetaData = ssc.getChartMeta();
				addBPMChanges(meta);
				addEvents(ssc);

				result.scrollVelocities = [];
				result.offset = meta.offset;

				fnf.fromFormat(ssc);

			case 'qua':
				var qua:CustomQuaver = cast new CustomQuaver().fromFile(file);
				addBPMChanges(qua.getChartMeta());
				addEvents(qua);
				result.scrollVelocities = qua.getScrollVelocities();
				result.snapRelativeToChanges = false;

				fnf.fromFormat(qua);

			case 'osu':
				var osu:OsuMania = new OsuMania().fromFile(file);
				addBPMChanges(osu.getChartMeta());
				addEvents(osu);

				result.snapRelativeToChanges = false;

				fnf.fromFormat(osu);
		}

		// now we convert from fnf to the universal format
		// so [format] -> moonchart format -> fnf legacy -> universal format
		// what the fuck bro
		var fileMeta = fnf.getChartMeta();

		result.title = fileMeta.title;
		result.speed = fileMeta.scrollSpeeds.get(fnf.diffs[0]);
		
		result.keyCount = fnf.data.song.keyCount;
		if (result.keyCount == 0) result.keyCount = 4;

		for (section in fnf.data.song.notes) {
			for (note in section.sectionNotes) {
				result.notes.push({
					time: Math.max(0, note[0]),
					lane: Std.int(note[1] % result.keyCount),
					length: note[2],
					player: note[1] > (result.keyCount - 1) != section.mustHitSection ? 1 : 0,
					type: note.type
				});
			}
		}

		return result;
	}

	// if we're given a general path without an extension,
	// assume the file can be multiple chart formats
	//
	// if the path given *does* have a file extension, just
	// just try to find that exact file path
	static function findInFolder(asset:String) {
		var directories:Array<String> = ['assets'];
		for (addon in Addons.list) {
			if (!addon.enabled) continue;
			directories.push('addons/${addon.directory}');
		}

		var relativePath:Path = new Path(asset);
		var direct:Bool = relativePath.ext.length != 0;

		for (directory in directories) {
			//path = 'songs/ID/file.sm'
			if (direct) {
				var fullPath:String = directory + '/' + relativePath.toString();
				if (!FileSystem.exists(fullPath)) continue;
				return fullPath;

			//path = 'songs/ID/file'
			} else {
				var folderPath:String = directory + '/' + relativePath.dir;
				if (!FileSystem.exists(folderPath)) continue;

				var wantedDiff:String = relativePath.file;
				for (file in FileSystem.readDirectory(folderPath)) {
					if (!extensions.contains(Path.extension(file))) continue;

					var currentDiff:String = Path.withoutExtension(file);
					if (currentDiff != Util.format(wantedDiff)) continue;

					return folderPath + '/' + file;
				}
			}
		}

		return '';
	}
}