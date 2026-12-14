#include "SimpleRoutingTree.h"
#ifdef PRINTFDBG_MODE
	#include "printf.h"
#endif

module SRTreeC
{
	uses interface Boot;
	uses interface Leds;
	uses interface Random;
	uses interface ParameterInit<uint16_t> as SeedInit;
	uses interface SplitControl as RadioControl;
#ifdef SERIAL_EN
	uses interface SplitControl as SerialControl;
#endif

	uses interface Packet as RoutingPacket;
	uses interface AMSend as RoutingAMSend;
	uses interface AMPacket as RoutingAMPacket;
	
	uses interface AMSend as NotifyAMSend;
	uses interface AMPacket as NotifyAMPacket;
	uses interface Packet as NotifyPacket;

#ifdef SERIAL_EN
	uses interface AMSend as SerialAMSend;
	uses interface AMPacket as SerialAMPacket;
	uses interface Packet as SerialPacket;
#endif
	uses interface Timer<TMilli> as Led0Timer;
	uses interface Timer<TMilli> as Led1Timer;
	uses interface Timer<TMilli> as Led2Timer;
	uses interface Timer<TMilli> as NotifyTimer;
	uses interface Timer<TMilli> as LostTaskTimer;
	
	uses interface Receive as RoutingReceive;
	uses interface Receive as NotifyReceive;
	uses interface Receive as SerialReceive;
	
	uses interface PacketQueue as RoutingSendQueue;
	uses interface PacketQueue as RoutingReceiveQueue;
	
	uses interface PacketQueue as NotifySendQueue;
	uses interface PacketQueue as NotifyReceiveQueue;
}
implementation
{
	uint16_t  roundCounter;
	
	message_t radioRoutingSendPkt;
	message_t radioNotifySendPkt;
	
	
	message_t serialPkt;
	//message_t serialRecPkt;
	
	bool RoutingSendBusy=FALSE;
	bool NotifySendBusy=FALSE;

#ifdef SERIAL_EN
	bool serialBusy=FALSE;
#endif
	
	bool lostRoutingSendTask=FALSE;
	bool lostNotifySendTask=FALSE;
	bool lostRoutingRecTask=FALSE;
	bool lostNotifyRecTask=FALSE;
	//////////////////////////////////////////////////////////////////ATTRIBUTES////////////////////////////////////////////////////////////////////////////////////////////////////
	uint8_t curdepth;
	uint8_t curfunc; //CHANGE HERE! In order to save the aggregate function to be executed/retransmitted each round!
	uint16_t parentID;
	uint16_t sensorValue;
	uint32_t deadline; //Time period for sync 
	uint32_t sum; // Aggregation results
	uint16_t count;
	uint64_t sumsq;
	/////////////////////////////////////////////////////////////////ALL TASKS ARE HERE/////////////////////////////////////////////////////////////////////////////////////////////
	task void sendRoutingTask();
	task void sendNotifyTask();
	task void receiveRoutingTask();
	task void receiveNotifyTask();
	task void enqueueRoutingTask();

	uint8_t generateAvrgMsg(message_t* tmp){
		NotifyParentMsgAvrg* mnpkt;

		//===========Create message=====================	
			mnpkt = (NotifyParentMsgAvrg*) (call NotifyPacket.getPayload(tmp, sizeof(NotifyParentMsgAvrg)));
			if(mnpkt==NULL)
			{
				dbg("SRTreeC","NotifyTimer.fired(): No valid payload... \n");
#ifdef PRINTFDBG_MODE
				printf("NotifyTimer.fired(): No valid payload... \n");
				printfflush();
#endif
				return 0;
			}
			atomic{
			//mnpkt->parentID = parentID;
			mnpkt->sum = sum;
			mnpkt->count=count;
			}
		//======================================================
		return sizeof(NotifyParentMsgAvrg);
	}

	uint8_t generateSumMsg(message_t* tmp){
		NotifyParentMsgSum* mnpkt;

		//===========Create message=====================	
			mnpkt = (NotifyParentMsgSum*) (call NotifyPacket.getPayload(tmp, sizeof(NotifyParentMsgSum)));
			if(mnpkt==NULL)
			{
				dbg("SRTreeC","NotifyTimer.fired(): No valid payload... \n");
#ifdef PRINTFDBG_MODE
				printf("NotifyTimer.fired(): No valid payload... \n");
				printfflush();
#endif
				return 0;
			}
			atomic{
			//mnpkt->parentID = parentID;
			mnpkt->sum = sum;
			}
		//======================================================
		return sizeof(NotifyParentMsgSum);
	}

	uint8_t generateMaxMsg(message_t* tmp){
		NotifyParentMsgMax* mnpkt;

		//===========Create message=====================	
			mnpkt = (NotifyParentMsgMax*) (call NotifyPacket.getPayload(tmp, sizeof(NotifyParentMsgMax)));
			if(mnpkt==NULL)
			{
				dbg("SRTreeC","NotifyTimer.fired(): No valid payload... \n");
#ifdef PRINTFDBG_MODE
				printf("NotifyTimer.fired(): No valid payload... \n");
				printfflush();
#endif
				return 0;
			}
			atomic{
			//mnpkt->parentID = parentID;
			mnpkt->max = sum;
			}
		//======================================================
		return sizeof(NotifyParentMsgMax);
	}

	uint8_t generateVarMsg(message_t* tmp){
		NotifyParentMsg* mnpkt;

		//===========Create message=====================	
			mnpkt = (NotifyParentMsg*) (call NotifyPacket.getPayload(tmp, sizeof(NotifyParentMsg)));
			if(mnpkt==NULL)
			{
				dbg("SRTreeC","NotifyTimer.fired(): No valid payload... \n");
#ifdef PRINTFDBG_MODE
				printf("NotifyTimer.fired(): No valid payload... \n");
				printfflush();
#endif
				return 0;
			}
			atomic{
			//mnpkt->parentID = parentID;
			mnpkt->sum = sum;
			mnpkt->count=count;
			mnpkt->sumsq=sumsq;
			}
		//======================================================
		return sizeof(NotifyParentMsg);
	}

	//Calculate results based on the aggregate function
	void calculateResults(){
		printf("========================================================================\n");
		printf("Results for round: %d\n",roundCounter);
		printf("Sum: %d\nSum of squares: %d\nCount: %d\n",sum,sumsq,count);
		if (curfunc==4){ //MAX
			printf("MAX = %d\n",sum);
			return;
		}
		if (curfunc == 3){//Variance
			printf("VARIANCE = %.2f\n",((double)sumsq/(double)count)-(((double)sum/(double)count)*((double)sum/(double)count)));
			return;
		} 
		if (curfunc == 2){//Average
			printf("AVERAGE = %.2f\n",(double)sum/(double)count);
			return;
		}
		if(curfunc == 1){//Sum
			printf("SUM = %d\n",sum);
			return;
		}
	}

	//Function that calculates the millisecond value that each of the current nodes children has to respond to the query with a randomized jitter to avoid overlap
	uint32_t getDeadline(){
		uint32_t new_deadline,grace_period;
		grace_period = deadline * ((double)PERCENTAGE/100);
		new_deadline = deadline - (curdepth * TIMER_FAST_PERIOD);
		if(TOS_NODE_ID!=0){//No need for roots timer to jitter 
			new_deadline = new_deadline - (uint32_t)grace_period + 
				(call Random.rand16() % (MAXIMUM_JITTER - MINIMUM_JITTER + 1));
		}
		return new_deadline;
	}

	//Randomly select epoch duration
	uint8_t determineEpochDuration(){
		uint8_t interval;
		
		interval = (uint8_t) (MINIMUM_ROUND_DURATION + 
			(call Random.rand16() % (MAXIMUM_ROUND_DURATION - MINIMUM_ROUND_DURATION + 1)));
		
		return interval;
		
	}

	//Choose which function we are gonna run
	void chooseAggregate(){
		curfunc = (uint8_t)(1+ (call Random.rand16() % 4));
		dbg("SRTreeC","Aggregate chosen for this simulation: %d\n", curfunc);
	}

	//Random value for each sensor reading
	void updateSensorValue() {
		uint16_t lower;
		uint16_t upper;

		lower = (3 * sensorValue + 3) / 4;
		upper = (5 * sensorValue) / 4;

		if (lower < 1)
			lower = 1;

		if (upper > 100)
			upper = 100;

		
		sensorValue = (uint16_t)(lower +
			(call Random.rand16() % (upper - lower + 1)));
		
		dbg("SRTreeC","Node %d chose value %d for this round!\n", TOS_NODE_ID, sensorValue);

	}
	
	event void RadioControl.startDone(error_t err)
	{
		if (err == SUCCESS)
		{
			dbg("Radio" , "Radio initialized successfully!!!\n");
#ifdef PRINTFDBG_MODE
			printf("Radio initialized successfully!!! NEW NEW NEW\n");
			printfflush();
#endif
			if (TOS_NODE_ID==0)
			{	
				//After radio has initialized the root chooses an epoch duration and broadcast the first routing message
				deadline = determineEpochDuration() * TIMER_MULTIPLIER;
			    dbg("SRTreeC","Choosing round duration for round: %d as %d\n", roundCounter, deadline);
				post enqueueRoutingTask(); 
				
			}
		}
		else
		{
			dbg("Radio" , "Radio initialization failed! Retrying...\n");
#ifdef PRINTFDBG_MODE
			printf("Radio initialization failed! Retrying...\n");
			printfflush();
#endif
			call RadioControl.start();
		}
	}


//============================HELPER FUNCTIONS WE DIDN'T TOUCH============================================================
	
	void setLostRoutingSendTask(bool state)
	{
		atomic{
			lostRoutingSendTask=state;
		}
		if(state==TRUE)
		{
			//call Leds.led2On();
		}
		else 
		{
			//call Leds.led2Off();
		}
	}
	
	void setLostNotifySendTask(bool state)
	{
		atomic{
		lostNotifySendTask=state;
		}
		
		if(state==TRUE)
		{
			//call Leds.led2On();
		}
		else 
		{
			//call Leds.led2Off();
		}
	}
	
	void setLostNotifyRecTask(bool state)
	{
		atomic{
		lostNotifyRecTask=state;
		}
	}
	
	void setLostRoutingRecTask(bool state)
	{
		atomic{
		lostRoutingRecTask=state;
		}
	}
	void setRoutingSendBusy(bool state)
	{
		atomic{
		RoutingSendBusy=state;
		}
		if(state==TRUE)
		{
			call Leds.led0On();
			call Led0Timer.startOneShot(TIMER_LEDS_MILLI);
		}
		else 
		{
			//call Leds.led0Off();
		}
	}
	
	void setNotifySendBusy(bool state)
	{
		atomic{
		NotifySendBusy=state;
		}
		dbg("SRTreeC","NotifySendBusy = %s\n", (state == TRUE)?"TRUE":"FALSE");
#ifdef PRINTFDBG_MODE
		printf("\t\t\t\t\t\tNotifySendBusy = %s\n", (state == TRUE)?"TRUE":"FALSE");
#endif
		
		if(state==TRUE)
		{
			call Leds.led1On();
			call Led1Timer.startOneShot(TIMER_LEDS_MILLI);
		}
		else 
		{
			//call Leds.led1Off();
		}
	}
#ifdef SERIAL_EN
	void setSerialBusy(bool state)
	{
		serialBusy=state;
		if(state==TRUE)
		{
			call Leds.led2On();
			call Led2Timer.startOneShot(TIMER_LEDS_MILLI);
		}
		else
		{
			//call Leds.led2Off();
		}
	}
#endif
//======================END OF UNTOUCHED HELPER FUNCTIONS=============================


//===============================EVENTS====================================================
	event void RadioControl.stopDone(error_t err)
	{ 
		dbg("Radio", "Radio stopped!\n");
#ifdef PRINTFDBG_MODE
		printf("Radio stopped!\n");
		printfflush();
#endif
	}

	event void SerialControl.startDone(error_t err)
	{
		if (err == SUCCESS)
		{
			dbg("Serial" , "Serial initialized successfully! \n");
#ifdef PRINTFDBG_MODE
			printf("Serial initialized successfully! \n");
			printfflush();
#endif
		}
		else
		{
			dbg("Serial" , "Serial initialization failed! Retrying... \n");
#ifdef PRINTFDBG_MODE
			printf("Serial initialization failed! Retrying... \n");
			printfflush();
#endif
			call SerialControl.start();
		}
	}

	event void SerialControl.stopDone(error_t err)
	{
		dbg("Serial", "Serial stopped! \n");
#ifdef PRINTFDBG_MODE
		printf("Serial stopped! \n");
		printfflush();
#endif
	}
	
	event void LostTaskTimer.fired()
	{
		if (lostRoutingSendTask)
		{
			post sendRoutingTask();
			setLostRoutingSendTask(FALSE);
		}
		
		if( lostNotifySendTask)
		{
			post sendNotifyTask();
			setLostNotifySendTask(FALSE);
		}
		
		if (lostRoutingRecTask)
		{
			post receiveRoutingTask();
			setLostRoutingRecTask(FALSE);
		}
		
		if ( lostNotifyRecTask)
		{
			post receiveNotifyTask();
			setLostNotifyRecTask(FALSE);
		}
	}

	event void Boot.booted()
	{
		sim_time_t delay = sim_time() % 1024;
		/////// arxikopoiisi radio kai serial
		call RadioControl.start();
		
		dbg("Boot", "random seed = %d\n", delay);
		call SeedInit.init(delay);
		setRoutingSendBusy(FALSE);
		setNotifySendBusy(FALSE);
#ifdef SERIAL_EN
		setSerialBusy(FALSE);
#endif
		roundCounter =0;
		sensorValue = 1 + (call Random.rand16() % 100);
		count = 0;
		sum = 0;
		sumsq = 0;
		
		if(TOS_NODE_ID==0) // an root
		{
#ifdef SERIAL_EN
			call SerialControl.start();
#endif
			curdepth=0;
			parentID=0;
			chooseAggregate();

			dbg("Boot", "curdepth = %d  ,  parentID= %d \n", curdepth , parentID);
#ifdef PRINTFDBG_MODE
			printf("Booted NodeID= %d : curdepth= %d , parentID= %d \n", TOS_NODE_ID ,curdepth , parentID);
			printfflush();
#endif
		}
		else
		{ //initialize out of bounds to detect errors and route properly(determine parent node see receiveRoutingTask)
			curdepth=-1;
			parentID=-1;
			curfunc = -1;
			dbg("Boot", "curdepth = %d  ,  parentID= %d \n", curdepth , parentID);
#ifdef PRINTFDBG_MODE
			printf("Booted NodeID= %d : curdepth= %d , parentID= %d \n", TOS_NODE_ID ,curdepth , parentID);
			printfflush();
#endif
		}
	}
	event void NotifyTimer.fired()
	{
		message_t tmp;
		error_t enqueueDone;
		uint8_t msgsize;
		NotifyParentMsg* mnpkt;

		dbg("SRTreeC", "NotifyTimer fired!  radioBusy = %s \n",(NotifySendBusy)?"True":"False");
#ifdef PRINTFDBG_MODE
		printfflush();
		printf("NotifyMsgTimer fired!  radioBusy = %s \n",(NotifySendBusy)?"True":"False");
		printfflush();
#endif
		updateSensorValue(); //Take a reading from the sensor
		if(curfunc<0 || curfunc>4){//Is the aggregation function valid?
			dbg("SRTreeC", "Invalid function (NotifyTimer.fired())");
		}
		else if(curfunc==4){//If the aggregate function is MAX
			sum = (sum>sensorValue) ? sum : sensorValue;
		}
		else{//All other cases
			sum += sensorValue;
			sumsq = sumsq + (sensorValue * sensorValue); 
			count++;
		}

		if (TOS_NODE_ID==0)
		{
			
			calculateResults();
			atomic{
			sum = 0;
			count =0;
			sumsq =0;
			}
			roundCounter+=1;
			dbg("SRTreeC", "\n ##################################### \n");
			dbg("SRTreeC", "#######   ROUND  %u    ############## \n", roundCounter);
			dbg("SRTreeC","Epoch duration for this round: %d\n", deadline);
			dbg("SRTreeC", "#####################################\n");

			return ; 
		}
	//=============Typical Send Queue logic===================
		if(call NotifySendQueue.full())
		{
#ifdef PRINTFDBG_MODE
			printf("NotifySendQueue is FULL!!! \n");
			printfflush();
#endif
			return;
		}
	//=======================================================	

	//===========Create message=====================	
		if (curfunc==4){ //MAX
			msgsize = generateMaxMsg(&tmp);
		}
		else if (curfunc == 3){//Variance
			msgsize = generateVarMsg(&tmp);
		} 
		else if (curfunc == 2){//Average
			msgsize = generateAvrgMsg(&tmp);
		}
		else if(curfunc == 1){//Sum
			msgsize = generateSumMsg(&tmp);
		}
		else{
			dbg("SRTreeC" , "Failed to create notify parent message... \n");
		}
	//======================================================
		atomic{
			sum = 0;
			count =0;
			sumsq =0;
			}
	//========Send the message==============================
		dbg("SRTreeC" , "Sending NotifyMsg... \n");

#ifdef PRINTFDBG_MODE
		printf("NodeID= %d : NotifyMsg sending...!!!! \n", TOS_NODE_ID);
		printfflush();
#endif		
		call NotifyAMPacket.setDestination(&tmp, parentID);
		call NotifyPacket.setPayloadLength(&tmp, msgsize); 
		
		enqueueDone=call NotifySendQueue.enqueue(tmp);
		
		if( enqueueDone==SUCCESS)
		{
			if (call NotifySendQueue.size()==1)
			{
				dbg("SRTreeC", "SendTask() posted!!\n");
#ifdef PRINTFDBG_MODE
				printf("SendTask() posted!!\n");
				printfflush();
#endif
				post sendNotifyTask();
			}
			
			dbg("SRTreeC","NotifyMsg enqueued successfully in SendingQueue!!!\n");
#ifdef PRINTFDBG_MODE
			printf("NotifyMsg enqueued successfully in SendingQueue!!!\n");
			printfflush();
#endif
		}
		else
		{
			dbg("SRTreeC","NotifyMsg failed to be enqueued in SendingQueue!!!");
#ifdef PRINTFDBG_MODE			
			printf("NotifyMsg failed to be enqueued in SendingQueue!!!\n");
			printfflush();
#endif
		}		
	}

//=============================EVENTS WE DIDN'T TOUCH===================================================

	event void Led0Timer.fired()
	{
		call Leds.led0Off();
	}
	event void Led1Timer.fired()
	{
		call Leds.led1Off();
	}
	event void Led2Timer.fired()
	{
		call Leds.led2Off();
	}
	
	event void RoutingAMSend.sendDone(message_t * msg , error_t err)
	{
		dbg("SRTreeC", "A Routing package sent... %s \n",(err==SUCCESS)?"True":"False");
#ifdef PRINTFDBG_MODE
		printf("A Routing package sent... %s \n",(err==SUCCESS)?"True":"False");
		printfflush();
#endif
		
		dbg("SRTreeC" , "Package sent %s \n", (err==SUCCESS)?"True":"False");
#ifdef PRINTFDBG_MODE
		printf("Package sent %s \n", (err==SUCCESS)?"True":"False");
		printfflush();
#endif
		setRoutingSendBusy(FALSE);
		
		if(!(call RoutingSendQueue.empty()))
		{
			post sendRoutingTask();
		}
	
		
	}
	
	event void NotifyAMSend.sendDone(message_t *msg , error_t err)
	{
		dbg("SRTreeC", "A Notify package sent... %s \n",(err==SUCCESS)?"True":"False");
#ifdef PRINTFDBG_MODE
		printf("A Notify package sent... %s \n",(err==SUCCESS)?"True":"False");
		printfflush();
#endif
		
	
		dbg("SRTreeC" , "Package sent %s \n", (err==SUCCESS)?"True":"False");
#ifdef PRINTFDBG_MODE
		printf("Package sent %s \n", (err==SUCCESS)?"True":"False");
		printfflush();
#endif
		setNotifySendBusy(FALSE);
		
		if(!(call NotifySendQueue.empty()))
		{
			post sendNotifyTask();
		}
		
		
	}
	
	event void SerialAMSend.sendDone(message_t* msg , error_t err)
	{
		if ( &serialPkt == msg)
		{
			dbg("Serial" , "Package sent %s \n", (err==SUCCESS)?"True":"False");
#ifdef PRINTFDBG_MODE
			printf("Package sent %s \n", (err==SUCCESS)?"True":"False");
			printfflush();
#endif
			setSerialBusy(FALSE);
			
		}
	}
	

	event message_t* NotifyReceive.receive( message_t* msg , void* payload , uint8_t len)
	{
		error_t enqueueDone;
		message_t tmp;
		uint16_t msource;
		
		msource = call NotifyAMPacket.source(msg);
		
		dbg("SRTreeC", "### NotifyReceive.receive() start ##### \n");
		dbg("SRTreeC", "Something received!!!  from %u \n", msource);
#ifdef PRINTFDBG_MODE		
		printf("Something Received!!!, len = %u , npm=%u , rm=%u\n",len, sizeof(NotifyParentMsg), sizeof(RoutingMsg));
		printfflush();
#endif
		atomic{
		memcpy(&tmp,msg,sizeof(message_t));
		}
		enqueueDone=call NotifyReceiveQueue.enqueue(tmp);
		
		if( enqueueDone== SUCCESS)
		{
#ifdef PRINTFDBG_MODE
			printf("posting receiveNotifyTask()!!!! \n");
			printfflush();
#endif
			post receiveNotifyTask(); 
		}
		else
		{
			dbg("SRTreeC","NotifyMsg enqueue failed!!! \n");
#ifdef PRINTFDBG_MODE
			printf("NotifyMsg enqueue failed!!! \n");
			printfflush();
#endif			
		}

		dbg("SRTreeC", "### NotifyReceive.receive() end ##### \n");
		return msg;
	}

	event message_t* RoutingReceive.receive( message_t * msg , void * payload, uint8_t len)
	{
		error_t enqueueDone;
		message_t tmp;
		uint16_t msource;
		
		msource =call RoutingAMPacket.source(msg);
		
		dbg("SRTreeC", "### RoutingReceive.receive() start ##### \n");
		dbg("SRTreeC", "Something received!!!  from %u \n",  msource);
#ifdef PRINTFDBG_MODE		
		printf("Something Received!!!, len = %u , npm=%u , rm=%u\n",len, sizeof(NotifyParentMsg), sizeof(RoutingMsg));
		printfflush();
#endif
		
		atomic{
		memcpy(&tmp,msg,sizeof(message_t));
		}
		enqueueDone=call RoutingReceiveQueue.enqueue(tmp);
		if(enqueueDone == SUCCESS)
		{
#ifdef PRINTFDBG_MODE
			printf("posting receiveRoutingTask()!!!! \n");
			printfflush();
#endif
			post receiveRoutingTask();
		}
		else
		{
			dbg("SRTreeC","RoutingMsg enqueue failed!!! \n");
#ifdef PRINTFDBG_MODE
			printf("RoutingMsg enqueue failed!!! \n");
			printfflush();
#endif			
		}
	
		
		dbg("SRTreeC", "### RoutingReceive.receive() end ##### \n");
		return msg;
	}
	
	event message_t* SerialReceive.receive(message_t* msg , void* payload , uint8_t len)
	{
		// when receiving from serial port
		dbg("Serial","Received msg from serial port \n");
#ifdef PRINTFDBG_MODE
		printf("Reveived message from serial port \n");
		printfflush();
#endif
		return msg;
	}
	
	////////////// Tasks implementations /////////////////////////////
	//////////////////////////////////////////////////////////////////
	/////////////////////////////////////////////////////////////////
	/////////////////////////////////////////////////////////////////
	
	task void enqueueRoutingTask(){
		message_t tmp;
		error_t enqueueDone;
		uint32_t new_deadline;
		
		RoutingMsg* mrpkt;
		dbg("SRTreeC", "Request to send routing message!  radioBusy = %s \n",(RoutingSendBusy)?"True":"False");
#ifdef PRINTFDBG_MODE
		printfflush();
		printf("Request to send routing message!  radioBusy = %s \n",(RoutingSendBusy)?"True":"False");
		printfflush();
#endif
		if(call RoutingSendQueue.full())
		{
#ifdef PRINTFDBG_MODE
			printf("RoutingSendQueue is FULL!!! \n");
			printfflush();
#endif
			return;
		}

		mrpkt = (RoutingMsg*) (call RoutingPacket.getPayload(&tmp, sizeof(RoutingMsg)));
		if(mrpkt==NULL)
		{
			dbg("SRTreeC","RoutingMsgTimer.fired(): No valid payload... \n");
#ifdef PRINTFDBG_MODE
			printf("RoutingMsgTimer.fired(): No valid payload... \n");
			printfflush();
#endif
			return;
		}

		
		
		atomic{
		mrpkt->depth = curdepth;
		mrpkt->func = curfunc; //PACKET CREATION
		mrpkt->deadline = deadline / TIMER_MULTIPLIER;
		}
		dbg("SRTreeC" , "Sending RoutingMsg... \n");

#ifdef PRINTFDBG_MODE
		printf("NodeID= %d : RoutingMsg sending...!!!! \n", TOS_NODE_ID);
		printfflush();
#endif		
		printf("Node: %d starting notify timer with deadline: %d\n", TOS_NODE_ID, getDeadline());
		call NotifyTimer.startPeriodic(getDeadline()); //Start the timer exactly before rebroadcast to sync as much as possible
		call RoutingAMPacket.setDestination(&tmp, AM_BROADCAST_ADDR);
		call RoutingPacket.setPayloadLength(&tmp, sizeof(RoutingMsg));
		
		enqueueDone=call RoutingSendQueue.enqueue(tmp);
		
		if( enqueueDone==SUCCESS)
		{
			
			if (call RoutingSendQueue.size()==1)
			{
				dbg("SRTreeC", "SendTask() posted!!\n");
#ifdef PRINTFDBG_MODE
				printf("SendTask() posted!!\n");
				printfflush();
#endif
				post sendRoutingTask();
			}
			
			dbg("SRTreeC","RoutingMsg enqueued successfully in SendingQueue!!!\n");
#ifdef PRINTFDBG_MODE
			printf("RoutingMsg enqueued successfully in SendingQueue!!!\n");
			printfflush();
#endif
		}
		else
		{
			dbg("SRTreeC","RoutingMsg failed to be enqueued in SendingQueue!!!");
#ifdef PRINTFDBG_MODE			
			printf("RoutingMsg failed to be enqueued in SendingQueue!!!\n");
			printfflush();
#endif
		}	
	}


	task void sendRoutingTask()
	{
		uint8_t mlen;
		uint16_t mdest;
		error_t sendDone;

		
#ifdef PRINTFDBG_MODE
		printf("SendRoutingTask(): Starting....\n");
		printfflush();
#endif
		if (call RoutingSendQueue.empty())
		{
			dbg("SRTreeC","sendRoutingTask(): Q is empty!\n");
#ifdef PRINTFDBG_MODE		
			printf("sendRoutingTask():Q is empty!\n");
			printfflush();
#endif
			return;
		}
		
		
		if(RoutingSendBusy)
		{
			dbg("SRTreeC","sendRoutingTask(): RoutingSendBusy= TRUE!!!\n");
#ifdef PRINTFDBG_MODE
			printf(	"sendRoutingTask(): RoutingSendBusy= TRUE!!!\n");
			printfflush();
#endif
			setLostRoutingSendTask(TRUE);
			return;
		}
		
		radioRoutingSendPkt = call RoutingSendQueue.dequeue();
		
		mlen= call RoutingPacket.payloadLength(&radioRoutingSendPkt);
		mdest=call RoutingAMPacket.destination(&radioRoutingSendPkt);
		if(mlen!=sizeof(RoutingMsg))
		{
			dbg("SRTreeC","\t\tsendRoutingTask(): Unknown message!!!\n");
#ifdef PRINTFDBG_MODE
			printf("\t\tsendRoutingTask(): Unknown message!!!!\n");
			printfflush();
#endif
			return;
		}
		sendDone=call RoutingAMSend.send(mdest,&radioRoutingSendPkt,mlen);
		
		if ( sendDone== SUCCESS)
		{
			dbg("SRTreeC","sendRoutingTask(): Send returned success!!!\n");
#ifdef PRINTFDBG_MODE
			printf("sendRoutingTask(): Send returned success!!!\n");
			printfflush();
#endif
			setRoutingSendBusy(TRUE);
		}
		else
		{
			dbg("SRTreeC","send failed!!!\n");
#ifdef PRINTFDBG_MODE
			printf("SendRoutingTask(): send failed!!!\n");
#endif
			//setRoutingSendBusy(FALSE);
		}
	}
	/**
	 * dequeues a message and sends it
	 */
task void sendNotifyTask()
	{
		uint8_t mlen;
		error_t sendDone;
		uint16_t mdest;
		
#ifdef PRINTFDBG_MODE
		printf("SendNotifyTask(): going to send one more package.\n");
		printfflush();
#endif
		if (call NotifySendQueue.empty())
		{
			dbg("SRTreeC","sendNotifyTask(): Q is empty!\n");
#ifdef PRINTFDBG_MODE		
			printf("sendNotifyTask():Q is empty!\n");
			printfflush();
#endif
			return;
		}
		
		if(NotifySendBusy==TRUE)
		{
			dbg("SRTreeC","sendNotifyTask(): NotifySendBusy= TRUE!!!\n");
#ifdef PRINTFDBG_MODE
			printf(	"sendTask(): NotifySendBusy= TRUE!!!\n");
			printfflush();
#endif
			setLostNotifySendTask(TRUE);
			return;
		}
		
		radioNotifySendPkt = call NotifySendQueue.dequeue();
		
		mlen=call NotifyPacket.payloadLength(&radioNotifySendPkt);
		
		if((mlen<sizeof(NotifyParentMsgMax)) || (mlen>sizeof(NotifyParentMsg)))
		{
			dbg("SRTreeC", "\t\t sendNotifyTask(): Unknown message!!\n");
#ifdef PRINTFDBG_MODE
			printf("\t\t sendNotifyTask(): Unknown message!!\n");
			printfflush();
#endif
			return;
		}
		
		dbg("SRTreeC" , " sendNotifyTask(): mlen = %u  senderID= %u \n",mlen,TOS_NODE_ID);
#ifdef PRINTFDBG_MODE
		printf("\t\t\t\t sendNotifyTask(): mlen=%u\n",mlen);
		printfflush();
#endif
		mdest= call NotifyAMPacket.destination(&radioNotifySendPkt);
		
		sendDone=call NotifyAMSend.send(mdest,&radioNotifySendPkt, mlen);
		
		if ( sendDone== SUCCESS)
		{
			dbg("SRTreeC","sendNotifyTask(): Send returned success!!!\n");
#ifdef PRINTFDBG_MODE
			printf("sendNotifyTask(): Send returned success!!!\n");
			printfflush();
#endif
			setNotifySendBusy(TRUE);
		}
		else
		{
			dbg("SRTreeC","send failed!!!\n");
#ifdef PRINTFDBG_MODE
			printf("SendNotifyTask(): send failed!!!\n");
#endif
		}
	}
	////////////////////////////////////////////////////////////////////
	//*****************************************************************/
	///////////////////////////////////////////////////////////////////
	/**
	 * dequeues a message and processes it
	 */
	
	task void receiveRoutingTask()
	{
		uint8_t len,senderID;
		message_t radioRoutingRecPkt;
		
#ifdef PRINTFDBG_MODE
		printf("ReceiveRoutingTask():received msg...\n");
		printfflush();
#endif
		radioRoutingRecPkt= call RoutingReceiveQueue.dequeue();
		
		len= call RoutingPacket.payloadLength(&radioRoutingRecPkt);
		
		dbg("SRTreeC","ReceiveRoutingTask(): len=%u \n",len);
#ifdef PRINTFDBG_MODE
		printf("ReceiveRoutingTask(): len=%u!\n",len);
		printfflush();
#endif
		// processing of radioRecPkt
		
				
		if(len == sizeof(RoutingMsg))
		{
			RoutingMsg * mpkt = (RoutingMsg*) (call RoutingPacket.getPayload(&radioRoutingRecPkt,len));
			senderID = call RoutingAMPacket.source(&radioRoutingRecPkt);
			dbg("SRTreeC" , "receiveRoutingTask():senderID= %d , depth= %d, func= %d with own parentID= %d\n", senderID , mpkt->depth, mpkt->func,parentID);
#ifdef PRINTFDBG_MODE
			printf("NodeID= %d , RoutingMsg received! \n",TOS_NODE_ID);
			printf("receiveRoutingTask(): senderID= %d , depth= %d with own parentID\n", senderID , mpkt->depth,parent);
			printfflush();
#endif
			if ( (parentID<0)||(parentID>=65535)||(senderID==parentID))
			{
				// tote den exei akoma patera
				atomic{
					parentID= senderID;
					curdepth= mpkt->depth + 1;
					curfunc= mpkt->func;
					deadline= (mpkt->deadline) * TIMER_MULTIPLIER;
					printf("NodeID= %d routed with: curdepth= %d , parentID= %d, deadline= %d \n", TOS_NODE_ID ,curdepth , parentID, deadline);
				}
#ifdef PRINTFDBG_MODE
				printf("NodeID= %d : curdepth= %d , parentID= %d \n", TOS_NODE_ID ,curdepth , parentID);
				printfflush();
#endif			
				//Set all vars to 0 to get new rounds values
				atomic{
				sum = 0;
				count =0;
				sumsq =0;
				}
				post enqueueRoutingTask();
			}
		}
		else
		{
			dbg("SRTreeC","receiveRoutingTask():Empty message!!! \n");
#ifdef PRINTFDBG_MODE
			printf("receiveRoutingTask():Empty message!!! \n");
			printfflush();
#endif
			setLostRoutingRecTask(TRUE);
			return;
		}
		
	}


////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////	
	
	 
	task void receiveNotifyTask()
	{
		uint8_t len;
		uint16_t src,dest;
		message_t radioNotifyRecPkt;
		
#ifdef PRINTFDBG_MODE
		printf("ReceiveNotifyTask():received msg...\n");
		printfflush();
#endif
		radioNotifyRecPkt= call NotifyReceiveQueue.dequeue();
		
		len= call NotifyPacket.payloadLength(&radioNotifyRecPkt);
		src = call NotifyAMPacket.source(&radioNotifyRecPkt);
		dest = call NotifyAMPacket.destination(&radioNotifyRecPkt);
		dbg("SRTreeC","ReceiveNotifyTask(): len=%u \n",len);
#ifdef PRINTFDBG_MODE
		printf("ReceiveNotifyTask(): len=%u!\n",len);
		printfflush();
#endif
		if((len >= sizeof(NotifyParentMsgMax)) && (len<=sizeof(NotifyParentMsg)))
		{	
			NotifyParentMsg* mt = (NotifyParentMsg*) (call NotifyPacket.getPayload(&radioNotifyRecPkt,len));
			dbg("SRTreeC" , "NotifyParentMsg received from %d !!! \n", src);
#ifdef PRINTFDBG_MODE
			printf("NodeID= %d NotifyParentMsg from senderID = %d!!! \n",TOS_NODE_ID , src);
			printfflush();
#endif
			if ( dest == TOS_NODE_ID) //Xeroume oti apeythynetai se emas to mnm 
			{
				
				if(len == sizeof(NotifyParentMsgMax)){
					NotifyParentMsgMax* mr = (NotifyParentMsgMax*) (call NotifyPacket.getPayload(&radioNotifyRecPkt,len));
					sum = (sum > mr->max) ? sum : mr->max; //MAXIMUM
					printf("Node %d received MAX notification from child %d with values: sum = %d, sumsq = %d, count = %d\n",TOS_NODE_ID,src,sum);
				}
				if(len == sizeof(NotifyParentMsgSum)){
					NotifyParentMsgSum* mr = (NotifyParentMsgSum*) (call NotifyPacket.getPayload(&radioNotifyRecPkt,len));
					sum += mr->sum; //SUM
					printf("Node %d received SUM notification from child %d with values: sum = %d, sumsq = %d, count = %d\n",TOS_NODE_ID,src,sum);
				}
				if(len == sizeof(NotifyParentMsgAvrg)){
					NotifyParentMsgAvrg* mr = (NotifyParentMsgAvrg*) (call NotifyPacket.getPayload(&radioNotifyRecPkt,len));
					count += mr->count; //AVERAGE
					sum += mr->sum;
					printf("Node %d received AVRG notification from child %d with values: sum = %d, count = %d\n",TOS_NODE_ID,src,sum,count);
				}
				if(len == sizeof(NotifyParentMsg)){
					NotifyParentMsg* mr = (NotifyParentMsg*) (call NotifyPacket.getPayload(&radioNotifyRecPkt,len));
					count += mr->count; //VARIANCE
					sum += mr->sum;
					sumsq += mr->sumsq;
					printf("Node %d received VAR notification from child %d with values: sum = %d, sumsq = %d, count = %d\n",TOS_NODE_ID,src,sum,sumsq,count);
				}
				
			
			}
		}
		else
		{
			dbg("SRTreeC","receiveNotifyTask():Empty message!!! \n");
#ifdef PRINTFDBG_MODE
			printf("receiveNotifyTask():Empty message!!! \n");
			printfflush();
#endif
			setLostNotifyRecTask(TRUE);
			return;
		}
		
	}
	
}


