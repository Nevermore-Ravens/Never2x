package funkin.states;

import lime.app.Event;
import nevermore.core.Chart;
import nevermore.play.*;

import funkin.core.scripts.ScriptList;
import funkin.core.chart.EventHandler;
import funkin.core.scoring.*;
import funkin.core.accuracy.*;
import funkin.core.N2XStatistics;
import funkin.core.Meta;
import funkin.ui.play.*;
import funkin.ui.play.ComboDisplay.Number;
import funkin.objects.Stage;
import funkin.objects.Lyrics;
import funkin.objects.Character;
import funkin.objects.NoteSplash;
import funkin.substates.PauseMenu;
import funkin.substates.ResultsScreen;
import funkin.substates.FailedMenu;
import funkin.signals.*;

class PlayState extends FunkinState {
	public static var songID:String = '';
	public static var self:PlayState;
	var chart:Chart;
	var events:EventHandler;
	var playerID:Int = 1;

	public var notefield:NoteField;
	var leftStrumline:Strumline;
	var rightStrumline:Strumline;

	public var noteSkin:String = 'funkin';
	public var noteStyle:String = 'default';
	public var splashSkin:String = 'funkin';
	var extraTime:Float = 2500; // 2.5 seconds
	var downscroll:Bool = false;

	var hitErrorBar:HitErrorBar;

	var health(default, set):Float = 50;
	function set_health(value:Float):Float {
		value = FlxMath.bound(value, 0, 100);
		if (value == 0) death();

		health = value;
		healthBar.updatePercent();

		updateIconStates();
		updateIconPositions();

		return value;
	}

	var iconSpacing:Float = 20;

	var stats:N2XStatistics;
	var scoring:ScoreHandler = new DefaultScoring();
	var accuracy:AccuracyHandler = new DefaultAccuracy();

	var hud:FlxSpriteGroup;
	var lyrics:Lyrics;
	var autoplayText:FlxText;
	var infoText:FlxText;
	var judgeSprite:JudgeDisplay;
	var comboSprite:ComboDisplay;

	var meta:MetaFile;
	var stage:Stage;
	var player:Character;
	var enemy:Character;
	var spectator:Character;

	var resetZoom:Bool = true;
	var defaultZoom:Float = 1.0;
	var zoomInterval:Int = 4;
	var zoomStrength:Float = 0.010;

	var camFollow:FlxObject;
	var camGame:FlxCamera;
	var camHUD:FlxCamera;
	var camOther:FlxCamera;

	var signals:GameSignals;
	var scripts:ScriptList;

	override function create():Void {
		PauseMenu.openCount = 0;

		signals = new GameSignals();

		FlxG.cameras.reset(camGame = new FlxCamera());
		FlxG.worldBounds.set(0, 0, FlxG.width, FlxG.height);
		camGame.bgColor.alpha = 0;

		camHUD = FlxG.cameras.add(new FlxCamera(), false);
		camHUD.bgColor.alphaFloat = 1 - (Settings.data.gameVisibility / 100);

		camOther = FlxG.cameras.add(new FlxCamera(), false);
		camOther.bgColor = 0x00;

		// to prevent more lag when you can't even see the game camera
		if (Settings.data.gameVisibility <= 0) {
			FlxG.camera.visible = false;
			FlxG.camera.active = false;
			camHUD.bgColor = 0x00;
		}

		super.create();
		Conductor.stop();
		meta = Meta.load(songID);

		if (Settings.data.pauseMusic != 'Song Instrumental' && Settings.data.pauseMusic != 'Off') {
			Assets.audio('music/' + Settings.data.pauseMusic + '.ogg');
		}
		Assets.audio('sfx/gameover-start.ogg');
		Assets.audio('sfx/gameover-loop.ogg');

		self = this;

		stats = {};

		events = new EventHandler();
		events.prepare = signals.prepareEvent.dispatch;
		events.triggered = signals.eventTriggered.dispatch;
		events.registerEvent("Retarget Camera", moveCamera);
		events.registerEvent("Zoom Camera", zoomCamera);
		events.registerEvent("Bump Interval", setZoomInterval);

		scripts = new ScriptList();
		scripts.loadFolder("scripts");
		scripts.loadFolder("songs/" + songID); // may become limited to only the addons list

		inline function makeChar(id:Null<String>) {
			if (id == null)
				return null;
			var char = new Character(0, 0, id);
			var script = scripts.loadFile("characters/" + char.name); // these may be attached to the instance itself later on but
			if (script != null) {
				script.set("character", char);
				script.call("loadedCharacter");
			}
			return char;
		}

		// TODO: make the strings customizible
		spectator = makeChar(meta.spectator);
		enemy = makeChar(meta.opponent);
		player = makeChar(meta.player);
		add(stage = new Stage(meta.stage));
		scripts.loadFile("stages/" + stage.name);
		scripts.call("loadedStage");
		signals.loadedStage.dispatch();

		// don't want the positions auto instantiating/adding (it's a whole story trust me it's for the better)
		if (spectator != null && stage.hasSpectatorPos())
			stage.spectatorPos.add(spectator);
		if (enemy != null && stage.hasEnemyPos())
			stage.enemyPos.add(enemy);
		if (player != null && stage.hasPlayerPos())
			stage.playerPos.add(player);

		defaultZoom = stage.zoom;
		camFollow = new FlxObject(stage.cameraPos.x, stage.cameraPos.y, 2, 2);
		if (stage.canMoveCamera)
			moveCamera(0);
		FlxG.camera.follow(camFollow, LOCKON, 0.1); // turns out our flixel still scrolls to the target the ol fps dependant way wuh oh
		FlxG.camera.zoom = stage.zoom;
		FlxG.camera.snapToTarget();

		Conductor.metronome = Settings.data.metronome;

		noteSkin = Settings.data.noteSkin;
		noteStyle = Settings.data.noteSkinStyle;
		splashSkin = Settings.data.noteSplashSkin;
		downscroll = Settings.data.downscroll;

		NoteStyling.updatePalette();
		// should i make like a NoteStyling.getStyleSafe?
		var meta = NoteStyling.getSkinMeta(noteSkin);
		noteStyle = noteStyle != "default" && meta.styleNames.exists(noteStyle) ? noteStyle : meta.styleKeys[0];

		var skin = NoteStyling.getSkinAndStyle(noteSkin, noteStyle);
		var strumlineHeight:Float = skin.spacing * Settings.data.strumSize;
		var strumlineYPos:Float = downscroll ? FlxG.height - 50 - strumlineHeight : 50;

		playerID = switch Settings.data.gameplayModifiers['playingSide'] {
			default: 1;
			case 'Opponent': 0;
		}

		leftStrumline = new Strumline(FlxG.width * 0.25, strumlineYPos, skin);
		leftStrumline.size = Settings.data.strumSize;
		rightStrumline = new Strumline(FlxG.width * 0.75, strumlineYPos, skin);
		rightStrumline.size = Settings.data.strumSize;

		add(notefield = new NoteField([leftStrumline, rightStrumline], playerID));
		notefield.tickSound.volume = Settings.data.sfxVolume;
		notefield.visible = !Settings.data.gameplayModifiers['blind'];
		notefield.autoplay = Settings.data.gameplayModifiers['autoplay'];
		notefield.assistTicks = Settings.data.assistTicks;
		notefield.scrollSpeed = Settings.data.scrollSpeed;
		notefield.scrollDirection = Settings.data.scrollDirection;
		notefield.background.alpha = Settings.data.laneUnderlay;
		notefield.cameras = [camHUD];
		notefield.noteHit = noteHit;
		notefield.noteMissed = noteMissed;
		notefield.sustainHit = sustainHit;
		notefield.sustainFinished = sustainFinished;
		notefield.sustainDropped = sustainDropped;

		for (i => strumline in notefield.strumlines.members) {
			var isPlayer:Bool = i == playerID;

			if (Settings.data.centeredNotes) {
				if (isPlayer) strumline.screenCenter(X);
				else strumline.visible = false;
			} else if (!isPlayer) {
				strumline.visible = Settings.data.opponentNotes;
			}
		}

		add(hud = new FlxSpriteGroup());
		hud.cameras = [camHUD];

		var popupX:Float = (Settings.data.popupOnField ? notefield.getStrumline(playerID).x : 0);

		add(judgeSprite = new JudgeDisplay(popupX + Settings.data.judgementPos[0], Settings.data.judgementPos[1]));
		judgeSprite.scaleBumped *= Settings.data.judgeScale;
		judgeSprite.scaleFlat *= Settings.data.judgeScale;
		judgeSprite.scale.set(judgeSprite.scaleFlat, judgeSprite.scaleFlat);
		judgeSprite.updateHitbox();
		judgeSprite.simple = Settings.data.simplePopup;
		judgeSprite.x -= judgeSprite.width * 0.5;
		judgeSprite.y -= judgeSprite.height * 0.5;
		judgeSprite.camera = camHUD;

		add(comboSprite = new ComboDisplay(popupX + Settings.data.comboPos[0], Settings.data.comboPos[1]));
		comboSprite.simple = judgeSprite.simple;
		comboSprite.scale.set(0.45 * Settings.data.comboScale, 0.45 * Settings.data.comboScale);
		comboSprite.cameras = [camHUD];
		comboSprite.colorMode = switch Settings.data.comboTinting {
			case "Per-Note": PER_NOTE;
			case "Clear Flag": CLEAR_FLAG;
			default: NONE;
		};
		if (Settings.data.popupPosSafety)
			guardPopupPositions();

		add(lyrics = new Lyrics());
		lyrics.cameras = [camHUD];
		lyrics.active = lyrics.visible = Settings.data.lyrics;

		load();
		makeHUD();
		if (splashSkin != "none")
			NoteSplash.getData(splashSkin, notefield.player.keyCount, notefield.player.luminizeReceptors);

		scripts.call("create");
		signals.finishedCreate.dispatch();
	}

	function openPauseMenu() {
		final substate:PauseMenu = new PauseMenu(chart.title, Difficulty.current, 0);
		substate.cameras = [camOther];

		openSubState(substate);
	}

	override function update(delta:Float) {
		super.update(delta);

		stats.update(delta);
		events.update(Conductor.clock);

		if (FlxG.keys.justPressed.F8) {
			notefield.autoplay = !notefield.autoplay;
			autoplayText.visible = notefield.autoplay;
		}

		updateCameraScale(delta);
		updateTimeText();
		updateIconScales(delta);
		updateIconPositions();

		if (Controls.justPressed('pause')) {
			openPauseMenu();
		}

		scripts.call("update", [delta]);
	}

	override function destroy():Void {
		Conductor.rate = 1;
		Conductor.metronome = false;
		Judgement.resetHits();
		scripts.call("destroy");
		super.destroy();

		self = null;
	}

	override function onAddonsReload() {
		var playingAddon = WeekData.list[WeekData.current].from;
		var newAddon = playingAddon == null ? null : Addons.getByID(playingAddon.directory);
		if (playingAddon == null || newAddon?.enabled == true) {
			Addons.current = newAddon;
			FunkinState.resetState();
		} else
			FunkinState.toMenu(new FreeplayState()); // ADDON DOES NOT EXIST DO NOT PROCEED
	}

	override function beatHit(beat:Int):Void {
		// there may be an offset and hud bump softcoding later on but
		if (
			Settings.data.cameraZooms.toLowerCase() != 'off' && 
			zoomInterval > 0 && beat % zoomInterval == 0
		) {
			FlxG.camera.zoom += zoomStrength * 2;
			camHUD.zoom += zoomStrength;
		}

		if (iconP1 != null) {
			iconP1.scale.set(1, 1);
			iconP1.updateHitbox();
		}
		if (iconP2 != null) {
			iconP2.scale.set(1, 1);
			iconP2.updateHitbox();
		}

		for (character in [player, enemy, spectator]) {
			if (character == null || !character.autoIdle || character.danceInterval <= 0 || beat % character.danceInterval != 0) continue;
			character.dance();
		}

		scripts.call("beatHit", [beat]);
	}

	function load() {
		chart = Chart.fromFile('songs/$songID' + '/' + Difficulty.current);
		stats.songName = chart.title;
		stats.difficulty = Difficulty.current;

		scripts.call("loadSong", [chart]);

		events.load(chart);
		notefield.load(chart, {
			scrollVelocities: Settings.data.gameplayModifiers['svs'],
			sustains: Settings.data.gameplayModifiers['sustains'],
			randomizedNotes: Settings.data.gameplayModifiers['randomizedNotes'],
			mirroredNotes: Settings.data.gameplayModifiers['mirroredNotes']
		});
		Conductor.clock.reset(chart);
		Conductor.clock.offset = chart.offset;

		// we'll add sub-rip title files later
		lyrics.load(Assets.main.getPath('songs/$songID/lyrics', ["json", "srt"]));

		Conductor.inst = Util.makeSound(Assets.audio('songs/$songID/Inst'));
		Conductor.inst.onComplete = function() songCompleted();

		stats.songLength = Conductor.inst.length;

		if (Assets.exists('songs/$songID/Vocals.ogg')) {
			Conductor.vocals = Util.makeSound(Assets.audio('songs/$songID/Vocals'));
		}
		
		// quickly plays the song and then stops it
		// so that when the song actually starts playing later
		// it doesn't stutter for a bit
		//
		// why does this actually work what the fuck
		Conductor.volume = 0; // to make sure we don't accidentally hear a sliver of the audio
		Conductor.inst.play();
		Conductor.inst.stop();

		if (Conductor.vocals != null) {
			Conductor.vocals.play();
			Conductor.vocals.stop();
		}

		Conductor.volume = Settings.data.musicVolume;
		Conductor.rate = Settings.data.gameplayModifiers['playbackRate'];

		// TODO: make this customizable
		Conductor.audioTime = -(extraTime * Conductor.rate);
		Conductor.clock.active = true;
		new FlxTimer().start(extraTime / 1000, function(_) {
			Conductor.play();
			updateTime = true;
		});
	}

	public function getCharacter(playerID:Int):Character {
		return switch playerID {
			default: null;

			case 0: enemy;
			case 1: player;
			case 2: spectator;
		}
	}

	function noteHit(strumline:Strumline, note:Note) {
		signals.noteHit.reset(this, strumline, note);
		scripts.call("noteHit", [signals.noteHit]);
		signals.noteHit.emit();

		var char = signals.noteHit.character;
		if (char != null) {
			char.playAnim(signals.noteHit.animation, true, signals.noteHit.animationSuffix);
			char.specialAnim = signals.noteHit.specialAnim;
		}

		var deviation:Float = signals.noteHit.deviation;
		var judgeID:Int = signals.noteHit.judgementIndex;
		var judge:Judgement = note.judgement;

		// update statistics before visuals
		if (signals.noteHit.registerHit) {
			stats.registerHit({
				time: Std.int(note.time),
				lane: note.lane,
				deviation: deviation
			});
			stats.hit(note.behavior, judge);
		}

		health += signals.noteHit.health;

		if (signals.noteHit.applyToScore)
			scoring.noteHit(note, deviation);
		if (signals.noteHit.applyToAccuracy)
			accuracy.noteHit(note, deviation);

		// now we update visuals
		updateInfo();
		if (signals.noteHit.registerHit)
			hitErrorBar.hit(deviation);

		if (signals.noteHit.noteSplash != null) {
			var splash = NoteSplash.getSplash(note.receptor);
			splash.hit(signals.noteHit.noteSplash, signals.noteHit.splashColor, signals.noteHit.luminzeSplash, note.receptor);
			signals.noteHit.spawnedSplash = splash;
		}

		if (signals.noteHit.displayJudge) {
			if (Settings.data.hideTightestJudge) {
				judgeSprite.visible = judgeID != 0;
			}

			if (judgeSprite.visible) judgeSprite.display(judgeID);
			updateJudgeCounter();
		}

		if (signals.noteHit.displayCombo) {
			comboSprite.display(stats.combo);
			comboSprite.colorizeCombo(judge, stats.clearType);
		}

		// "post is a bad practice" idk where i heard that but trust me this is useful here.
		scripts.call("noteHitPost", [signals.noteHit]);
		signals.noteHit.emitPost();
	}

	function noteMissed(strumline:Strumline, note:Note) {
		signals.noteMiss.reset(this, strumline, note);
		scripts.call("noteMiss", [signals.noteMiss]);
		signals.noteMiss.emit();

		var char = signals.noteMiss.character;
		if (char != null) {
			char.playAnim(signals.noteMiss.animation, true, signals.noteMiss.animationSuffix);
			char.specialAnim = signals.noteMiss.specialAnim;
		}

		health += signals.noteMiss.health;

		if (signals.noteMiss.applyToScore)
			scoring.noteMissed(note);
		if (signals.noteMiss.applyToAccuracy)
			accuracy.noteMissed(note);

		if (signals.noteMiss.registerMiss) {
			stats.registerHit({
				time: Std.int(note.time),
				lane: note.lane,
				deviation: Judgement.max.window,
				comboBreak: true
			});
			stats.miss();
		}

		if (signals.noteMiss.displayJudge) {
			judgeSprite.visible = true;
			judgeSprite.display();
			updateJudgeCounter();
		}
		if (signals.noteMiss.displayCombo)
			comboSprite.display(stats.combo);

		if (signals.noteMiss.registerMiss)
			hitErrorBar.hit(Judgement.max.window);

		updateInfo();
	}

	function sustainHit(strumline:Strumline, sustain:Sustain, mostRecent:Bool) {
		signals.sustainTick.reset(this, strumline, sustain, mostRecent);
		scripts.call("sustainTick", [signals.sustainTick]);
		signals.sustainTick.emit();

		var char = signals.sustainTick.character;
		if (char != null) {
			char.playAnim(signals.sustainTick.animation, true, signals.sustainTick.animationSuffix);
			char.specialAnim = signals.sustainTick.specialAnim;
		}
		health += signals.sustainTick.health;

		if (signals.sustainTick.applyToScore)
			scoring.sustainHit(sustain);
		if (signals.sustainTick.applyToAccuracy)
			accuracy.sustainHit(sustain);
	}

	function sustainFinished(strumline:Strumline, sustain:Sustain, deviation:Float) {
		signals.sustainFinish.reset(this, strumline, sustain, deviation);
		scripts.call("sustainFinish", [signals.sustainFinish]);
		signals.sustainFinish.emit();

		health += signals.sustainFinish.health;
		if (signals.sustainFinish.registerJudge) {
			signals.sustainFinish.judgement.hits++;

			judgeSprite.visible = true;
			judgeSprite.display(Judgement.current.indexOf(signals.sustainFinish.judgement));
			updateJudgeCounter();
			hitErrorBar.hit(signals.sustainFinish.deviation);
		}
	}

	function sustainDropped(strumline:Strumline, sustain:Sustain) {
		signals.sustainDrop.reset(this, strumline, sustain);
		scripts.call("sustainDrop", [signals.sustainDrop]);
		signals.sustainDrop.emit();

		var char = signals.sustainDrop.character;
		if (char != null) {
			char.playAnim(signals.sustainDrop.animation, true, signals.sustainDrop.animationSuffix);
			char.specialAnim = signals.sustainDrop.specialAnim;
		}

		health += signals.sustainDrop.health;
		if (signals.sustainDrop.registerDrop) {
			stats.registerHit({
				time: Std.int(sustain.time + sustain.length),
				lane: sustain.lane,
				deviation: Judgement.max.window,
				comboBreak: true
			});
			stats.miss();
		}
		
		if (signals.sustainDrop.applyToScore)
			scoring.sustainDropped(sustain);
		if (signals.sustainDrop.applyToAccuracy)
			accuracy.sustainDropped(sustain);

		if (signals.sustainDrop.displayJudge) {
			judgeSprite.visible = true;
			judgeSprite.display();
			updateJudgeCounter();
		}
		if (signals.sustainDrop.displayCombo)
			comboSprite.display(stats.combo);

		if (signals.sustainDrop.registerDrop)
			hitErrorBar.hit(Judgement.max.window);
		updateInfo();
	}

	var judgeNames:FlxText;
	var judgeCounters:FlxText;
	var clearTypeTxt:FlxText;
	var timeText:FlxText;
	var updateTime:Bool = false;
	var healthBar:Bar;
	var iconP1:CharIcon;
	var iconP2:CharIcon;
	function makeHUD() {
		if (hud == null) return;
		hud.clear();

		final isEnemy = Settings.data.gameplayModifiers['playingSide'] == 'Opponent';

		hud.add(healthBar = new Bar(0, downscroll ? 55 : 640, function() return health, 0, 100));
		healthBar.setColors(enemy?.healthColor ?? 0xFF404040, player?.healthColor ?? 0xFF00FF48);
		healthBar.screenCenter(X);
		healthBar.leftToRight = false;
		healthBar.alpha = Settings.data.healthBarAlpha;

		hud.add(hitErrorBar = new HitErrorBar());
		hitErrorBar.visible = Settings.data.hitErrorBar;
		hitErrorBar.screenCenter();

		var errorBarOffset:Float = 200;
		if (downscroll) hitErrorBar.y -= errorBarOffset;
		else hitErrorBar.y += errorBarOffset;

		if (player != null) {
			hud.add(iconP1 = new CharIcon(player.icon, true));
			iconP1.y = healthBar.y - (iconP1.height * 0.5);
			iconP1.alpha = Settings.data.healthBarAlpha;
		}

		if (enemy != null) {
			hud.add(iconP2 = new CharIcon(enemy.icon));
			iconP2.y = healthBar.y - (iconP2.height * 0.5);
			iconP2.alpha = Settings.data.healthBarAlpha;
		}

		updateIconPositions();

		// fuck it im pulling a forever engine
		hud.add(timeText = new FlxText(0, downscroll ? 675 : 15, 500, '${chart.title} (Starting....)', 18));
		timeText.screenCenter(X);
		timeText.alignment = 'center';
		timeText.font = Assets.getPath('fonts/LineSeed.ttf');
		timeText.borderStyle = FlxTextBorderStyle.OUTLINE;
		timeText.borderSize = 1.5;
		updateTimeText();
		timeText.visible = Settings.data.timeText;

		hud.add(infoText = new FlxText(0, downscroll ? 15 : 675, FlxG.width, '', 18));
		infoText.alignment = 'center';
		infoText.font = Assets.getPath('fonts/LineSeed.ttf');
		infoText.borderStyle = FlxTextBorderStyle.OUTLINE;
		infoText.borderSize = 1.5;

		hud.add(autoplayText = new FlxText(0, 0, FlxG.width, Languages.getText('autoplay'), 30));
		autoplayText.alignment = 'center';
		autoplayText.font = Assets.getPath('fonts/LineSeed.ttf');
		autoplayText.borderStyle = FlxTextBorderStyle.OUTLINE;
		autoplayText.borderSize = 1.5;
		autoplayText.screenCenter();
		autoplayText.visible = notefield.autoplay;

		hud.add(judgeNames = new FlxText(5, 0, 0, '', 18));
		judgeNames.font = Assets.getPath('fonts/LineSeed.ttf');
		judgeNames.color = stats.missColor; // sets the default format color to the miss color
		judgeNames.borderStyle = FlxTextBorderStyle.OUTLINE;
		judgeNames.borderSize = 1.5;
		judgeNames.visible = Settings.data.judgementCounter;
		generateJudgeColors();
		judgeNames.screenCenter(Y);
		if (isEnemy)
			judgeNames.x = FlxG.width - ((judgeNames.x + judgeNames.width) + 50) - 75;

		hud.add(judgeCounters = new FlxText((judgeNames.x + judgeNames.width) + 50, judgeNames.y, 75, '', judgeNames.size));
		judgeCounters.font = judgeNames.font;
		judgeCounters.alignment = 'right';
		judgeCounters.borderStyle = FlxTextBorderStyle.OUTLINE;
		judgeCounters.borderSize = 1.5;
		judgeCounters.wordWrap = false;
		judgeCounters.visible = Settings.data.judgementCounter;
		updateJudgeCounter();

		var clearTypePos = FlxPoint.get();
		if (Settings.data.judgementCounter) {
			clearTypePos.x = judgeNames.x + 45;
			clearTypePos.y = (judgeNames.y + judgeNames.height);
		} else {
			clearTypePos.x = isEnemy ? FlxG.width - 10 - judgeCounters.fieldWidth : 10;
			clearTypePos.y = FlxG.height - 30;
		}

		hud.add(clearTypeTxt = new FlxText(
			clearTypePos.x, 
			clearTypePos.y, 
			judgeCounters.fieldWidth, '', judgeNames.size
		));
		clearTypeTxt.font = judgeNames.font;
		clearTypeTxt.borderStyle = FlxTextBorderStyle.OUTLINE;
		clearTypeTxt.borderSize = 1.5;
		clearTypeTxt.alignment = Settings.data.judgementCounter ? 'center' : (isEnemy ? 'right' : 'left');

		updateInfo();
		infoText.screenCenter(X);

		hud.visible = !Settings.data.hideHUD;
	}

	public function generateJudgeColors() {
		if (!Settings.data.judgementCounter) return;

		judgeNames.clearFormats();
		judgeNames.text = "";
		var lastNameEnd:Int = 0;
		for (i in 0 ... Judgement.current.length) {
			final judge:Judgement = Judgement.current[i];

			var nameLength:Int = judge.name.length;
			var shortenedName:String = judge.name.charAt(0) + judge.name.charAt(nameLength - 1);

			judgeNames.text += shortenedName.toUpperCase() + "\n";
			judgeNames.addFormat(new FlxTextFormat(judge.color), lastNameEnd, judgeNames.text.length);
			lastNameEnd = judgeNames.text.length;
		}
		var shortenedName:String = stats.missName.charAt(0) + stats.missName.charAt(stats.missName.length - 1);
		judgeNames.text += shortenedName.toUpperCase();
		judgeNames.updateHitbox();
	}

	function updateJudgeCounter() {
		if (!Settings.data.judgementCounter) return;

		judgeCounters.text = '';
		for (i in 0 ... Judgement.current.length) {
			var hits:String = Util.moneyString(Judgement.current[i].hits);
			judgeCounters.text += hits + '\n';
		}

		judgeCounters.text += Util.moneyString(stats.misses);
	}

	function guardPopupPositions() {
		var comboNum = comboSprite.members[0];
		if (comboNum == null)
			comboSprite.add(comboNum = new Number(comboSprite.sheet));
		comboNum.scale.copyFrom(comboSprite.scale);
		comboNum.updateHitbox();
		
		var strumlineHeight:Float = notefield.player.skin.spacing * Settings.data.strumSize;
		var strumlineYPos:Float = notefield.player.y;
		var comboLeft = comboSprite.x + (comboNum.width + comboSprite.spacing) * (-comboSprite.length * 0.5);
		var comboRight = comboSprite.x + (comboNum.width + comboSprite.spacing) * (comboSprite.length * 0.5);
		
		// long
		var overlapsJudge = judgeSprite.x < notefield.player.findMaxX() && judgeSprite.x + judgeSprite.width > notefield.player.findMinX() 
							&& judgeSprite.y < strumlineYPos + strumlineHeight + 20 && judgeSprite.y + judgeSprite.height > strumlineYPos - 20;
		var overlapsCombo = comboLeft < notefield.player.findMaxX() && comboRight > notefield.player.findMinX()
							&& comboSprite.y < strumlineYPos + strumlineHeight + 20 && comboSprite.y + comboNum.height > strumlineYPos - 20;
		var distance = FlxMath.vectorLength(comboSprite.x - judgeSprite.x, comboSprite.y - judgeSprite.y);

		if (overlapsJudge || (overlapsCombo && distance <= 75))
			judgeSprite.screenCenter(Y);
		if (overlapsCombo || (overlapsJudge && distance <= 75))
			comboSprite.y = distance <= 75 ? judgeSprite.y + judgeSprite.height + 20 : 420;
	}

	dynamic function updateTimeText() {
		if (!Settings.data.timeText || !updateTime) return;

		var current:String = flixel.util.FlxStringUtil.formatTime(Conductor.audioTime * 0.001, false);
		var duration:String = flixel.util.FlxStringUtil.formatTime(Conductor.inst.length * 0.001, false);

		timeText.text = '${chart.title} ($current / $duration)';
	}

	function death() {
		if (Settings.data.gameplayModifiers['noFail']) return;

		stats.songTime = Conductor.audioTime;
		Conductor.rate = 1;
		Conductor.stop();

		for (camera in FlxG.cameras.list) camera.visible = false;
		camOther.visible = true;

		var menu = new FailedMenu(stats);
		menu.cameras = [camOther];
		openSubState(menu);
	}

	function updateInfo():Void {
		stats.clearType = stats.getClearType();

		stats.grade = stats.getGrade();
		stats.score = scoring.get(stats);
		stats.accuracy = accuracy.get(stats);
		stats.storeGraphPoint(Conductor.audioTime);

		if (!hud.visible) return;

		if (stats.clearType != CLEAR) {
			clearTypeTxt.text = stats.clearType;
			clearTypeTxt.color = stats.clearType.color;
		} else clearTypeTxt.visible = false;

		var scoreTxt:String = Languages.getFormattedText('info_text_score', [Util.moneyString(stats.score)]);
		var comboBreakTxt:String = Languages.getFormattedText('info_text_combo_breaks', [Util.moneyString(stats.comboBreaks)]);

		infoText.text = scoreTxt + ' | ' + comboBreakTxt;

		if (!Settings.data.hideAcc) {
			var accuracyTxt:String = Languages.getFormattedText('info_text_accuracy', [Util.truncateFloat(stats.accuracy, 3)]);
			infoText.text += ' | ' + accuracyTxt;
		}
	}

	dynamic function updateIconPositions():Void {
		if (iconP1 != null)
			iconP1.x = healthBar.barCenter + (150 * iconP1.scale.x - 150) / 2 - iconSpacing;
		if (iconP2 != null)
			iconP2.x = healthBar.barCenter - (150 * iconP2.scale.x) / 2 - iconSpacing * 2;
	}

	dynamic function updateIconStates() {
		if (iconP1 != null)
			iconP1.animation.curAnim.curFrame = healthBar.percent < 20 ? 1 : 0;
		if (iconP2 != null)
			iconP2.animation.curAnim.curFrame = healthBar.percent > 80 ? 1 : 0;
	}

	dynamic function updateIconScales(delta:Float):Void {
		var mult:Float = 1;
		if (iconP1 != null) {
			mult = FlxMath.lerp(0.8, iconP1.scale.x, Math.exp(-delta * 9));
			iconP1.scale.set(mult, mult);
			iconP1.centerOrigin();
		}

		if (iconP2 != null) {
			mult = FlxMath.lerp(0.8, iconP2.scale.x, Math.exp(-delta * 9));
			iconP2.scale.set(mult, mult);
			iconP2.centerOrigin();
		}
	}

	function updateCameraScale(delta:Float):Void {
		if (!resetZoom) return;

		final scalingMult:Float = Math.exp(-delta * 6);
		camGame.zoom = FlxMath.lerp(defaultZoom, camGame.zoom, scalingMult);
		camHUD.zoom = FlxMath.lerp(1, camHUD.zoom, scalingMult);
	}

	@:unreflective
	function songCompleted() {
		endSong();
	}

	// forceLeave:Bool - forces you to leave to the main menu
	public function endSong(?forceLeave:Bool = false) {
		if (stats.hitData.length == 0) {
			FunkinState.toMenu(new FreeplayState());
			return;
		}

		if (!forceLeave) {
			Scores.set({
				songID: songID,
				difficulty: Difficulty.current,
				score: stats.score,
				accuracy: stats.accuracy,
				modifiers: Settings.data.gameplayModifiers.copy()
			});

			Scores.save();
		}

		persistentUpdate = false;
		Conductor.stop();
		var results = new ResultsScreen(stats);
		results.cameras = [camOther];
		openSubState(results);
	}


	var camMoveTwn:FlxTween;
	public function moveCamera(target:Int, ?ease:String = "CLASSIC", ?duration:Float = 4, ?xOffset:Float = 0, ?yOffset:Float = 0, ?offset:Bool = false) {
		if (camMoveTwn != null)
			camMoveTwn.cancel();

		var char = getCharacter(target);
		if (char == null) {
			camFollow.setPosition(
				(offset ? camFollow.x : 0) + xOffset,
				(offset ? camFollow.y : 0) + yOffset
			);
		} else {
			var xMult = char.facingLeft != char.shouldFaceLeft ? -1 : 1;
			var midpoint = char.getMidpoint();
			midpoint.add(char.cameraOffset.x * xMult + xOffset, char.cameraOffset.y + yOffset);
	
			camFollow.setPosition(midpoint.x, midpoint.y);
			midpoint.put();
		}

		switch (ease) {
			case "CLASSIC": return;
			
			case "INSTANT":
				FlxG.camera.snapToTarget();

			default:
				var easeFunc = Util.easeFromString(ease);
				camMoveTwn = FlxTween.tween(FlxG.camera.scroll, {x: camFollow.x - FlxG.width * 0.5, y: camFollow.y - FlxG.height * 0.5}, duration * Conductor.semiquaver * 0.001, {ease: easeFunc});
		}
	}
	
	var camZoomTwn:FlxTween;
	public function zoomCamera(zoom:Float, ?ease:String = "CLASSIC", ?duration:Float = 4, ?mode:String = "direct") {
		if (camZoomTwn != null)
			camZoomTwn.cancel();

		var targetZoom = mode.toLowerCase() == "direct" ? zoom : zoom * stage.zoom;

		defaultZoom = targetZoom;
		switch (ease) {
			case "CLASSIC": return;

			case "INSTANT":
				FlxG.camera.zoom = targetZoom;
				
			default:
				var easeFunc = Util.easeFromString(ease);
				camZoomTwn = FlxTween.tween(FlxG.camera, {zoom: targetZoom}, duration * Conductor.semiquaver * 0.001, {ease: easeFunc});
		}
	}

	public function setZoomInterval(interval:Int, strength:Float) {
		zoomInterval = interval;
		zoomStrength = 0.010 * strength;
	}
}

class GameSignals {
	public var loadedStage:Event<Void->Void> = new Event<Void->Void>();
	public var finishedCreate:Event<Void->Void> = new Event<Void->Void>();

	public var prepareEvent:Event<ChartEvent->Bool->Void> = new Event<ChartEvent->Bool->Void>();
	public var eventTriggered:Event<ChartEvent->Void> = new Event<ChartEvent->Void>();

	public var noteHit:NoteHit = new NoteHit();
	public var noteMiss:NoteMiss = new NoteMiss();

	public var sustainTick:SustainTick = new SustainTick();
	public var sustainFinish:SustainFinish = new SustainFinish();
	public var sustainDrop:SustainDrop = new SustainDrop();

	public function new() {}
}